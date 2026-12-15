#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>

#include "canvas.h"
#include "sharing.h"
#include "include/core/SkBitmap.h"
#include "include/core/SkColorFilter.h"
#include "include/core/SkData.h"
#include "include/core/SkImage.h"
#include "include/core/SkMatrix.h"
#include "include/core/SkSurface.h"
#include "include/core/SkYUVAPixmaps.h"
#include "include/effects/SkRuntimeEffect.h"
#include "include/gpu/ganesh/GrBackendSurface.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/GrRecordingContext.h"
#include "include/gpu/ganesh/GrYUVABackendTextures.h"
#include "include/gpu/ganesh/SkImageGanesh.h"
#include "include/gpu/ganesh/SkSurfaceGanesh.h"
#include "include/gpu/ganesh/gl/GrGLBackendSurface.h"
#include "include/gpu/ganesh/gl/GrGLTypes.h"

// Names of the kernel for formats, and for "nobody said".
static constexpr uint32_t fourcc(char a, char b, char c, char d) { return uint32_t(a) | uint32_t(b) << 8 | uint32_t(c) << 16 | uint32_t(d) << 24; }
static constexpr uint32_t DRM_R8 = fourcc('R', '8', ' ', ' '), DRM_R16 = fourcc('R', '1', '6', ' '), DRM_GR1616 = fourcc('G', 'R', '3', '2');

/* Who has the planes. They stay until the graphics chip has drawn them, too. */
struct Owner {
    void (*release)(void *);
    void *owner;
    ~Owner() { if (release) release(owner); }
};

struct mg_frame {
    mg_frame_planes planes;
    std::shared_ptr<Owner> owner;
    // What has been made of it for drawing: on the graphics chip, or in memory.
    GrRecordingContext *context = nullptr;
    bool has_mipmaps = false;
    sk_sp<SkImage> image;

    /* Makes sure that the planes are in memory. */
    bool load() { return planes.planes[0] || (planes.load && planes.load(owner->owner, &planes) && planes.planes[0] && planes.planes[1]); }
};

/* ---- Films in HDR ----
 *
 * They write light up to 10 000 nits (PQ), or relative to the screen (HLG), and colours of
 * BT.2020, wider than a usual screen has. This brings them to one: white of paper and skin
 * keep the brightness they were made with (203 nits, as BT.2408 says, is white here); what
 * is brighter is pressed into what is left, after the curve of BT.2390, on the brightest of
 * red, green and blue so that colours keep their hue; colours that the screen lacks go
 * toward gray until they fit. The same is done on the graphics chip and, where there is
 * none, here. */

namespace tone {
constexpr double m1 = 0.1593017578125, m2 = 78.84375, c1 = 0.8359375, c2 = 18.8515625, c3 = 18.6875, white = 203;
/* Light written in PQ, 0 to 1, in nits; and back. */
static double pq_nits(double e) { const double p = std::pow(std::clamp(e, 0.0, 1.0), 1 / m2); return 10000 * std::pow(std::max(p - c1, 0.0) / (c2 - c3 * p), 1 / m1); }
static double pq_of(double nits) { const double y = std::pow(std::clamp(nits / 10000, 0.0, 1.0), m1); return std::pow((c1 + c2 * y) / (1 + c3 * y), m2); }

/* What the curve needs to know of one film. */
struct Curve {
    double source;  // its brightest, in PQ
    double most;    // white of the screen, relative to that
    double knee;    // where the curve starts to press
    bool presses;
    explicit Curve(const mg_frame_planes &p) {
        // HLG is made for a screen of 1000 nits. Of PQ, an unknown or unlikely peak is taken as 1000 too.
        const double peak = p.transfer == 2 || !(p.peak >= 400 && p.peak <= 10000) ? 1000 : p.peak;
        source = pq_of(peak), most = pq_of(white) / source, knee = 1.5 * most - 0.5, presses = peak > white;
    }
    /* Of nits, what they become. */
    double operator()(double nits) const {
        if (!presses) return nits;
        const double e = pq_of(nits) / source;
        if (e <= knee) return nits;
        const double t = std::min((e - knee) / (1 - knee), 1.0), t2 = t * t, t3 = t2 * t;
        return pq_nits(((2 * t3 - 3 * t2 + 1) * knee + (t3 - 2 * t2 + t) * (1 - knee) + (-2 * t3 + 3 * t2) * most) * source);
    }
};
/* BT.2020 to BT.709, both of light that is not yet written as a curve. */
constexpr double to709[9] = {1.660491, -0.587641, -0.072850, -0.124550, 1.132900, -0.008349, -0.018151, -0.100579, 1.118730};

/* Of the colours of the matrix, R'G'B' of BT.2020, those of a usual screen as 0 to 1, written as such (BT.1886). */
static void map(const Curve &curve, int transfer, double rgb[3]) {
    double light[3];
    if (transfer == 2) {
        // HLG: the light of the scene, and how a screen of 1000 nits shows it.
        constexpr double a = 0.17883277, b = 0.28466892, c = 0.55991073;
        for (int i = 0; i < 3; i++) { const double e = std::clamp(rgb[i], 0.0, 1.0); light[i] = e <= 0.5 ? e * e / 3 : (std::exp((e - c) / a) + b) / 12; }
        const double y = 0.2627 * light[0] + 0.6780 * light[1] + 0.0593 * light[2], gain = 1000 * std::pow(std::max(y, 1e-6), 0.2);
        for (double &l : light) l *= gain;
    } else {
        for (int i = 0; i < 3; i++) light[i] = pq_nits(rgb[i]);
    }
    double out[3];
    for (int i = 0; i < 3; i++) out[i] = to709[i * 3] * light[0] + to709[i * 3 + 1] * light[1] + to709[i * 3 + 2] * light[2];
    const double top = std::max({out[0], out[1], out[2]});
    if (top > 0) { const double f = curve(top) / top; for (double &o : out) o *= f; }
    const double y = 0.2126 * out[0] + 0.7152 * out[1] + 0.0722 * out[2], low = std::min({out[0], out[1], out[2]});
    if (low < 0 && y > 0) { const double f = y / (y - low); for (double &o : out) o = y + (o - y) * f; }
    for (int i = 0; i < 3; i++) rgb[i] = std::pow(std::clamp(out[i] / white, 0.0, 1.0), 1 / 2.4);
}

/* The same in SkSL, for the graphics chip. */
static const char *shader = R"(
uniform float hlg, source, most, knee, presses;
const float m1 = 0.1593017578125, m2 = 78.84375, c1 = 0.8359375, c2 = 18.8515625, c3 = 18.6875, white = 203.0;
float3 pq_nits(float3 e) { float3 p = pow(clamp(e, 0.0, 1.0), float3(1.0 / m2)); return 10000.0 * pow(max(p - c1, 0.0) / (c2 - c3 * p), float3(1.0 / m1)); }
float pq_of(float nits) { float y = pow(clamp(nits / 10000.0, 0.0, 1.0), m1); return pow((c1 + c2 * y) / (1.0 + c3 * y), m2); }
float pq_nit(float e) { float p = pow(clamp(e, 0.0, 1.0), 1.0 / m2); return 10000.0 * pow(max(p - c1, 0.0) / (c2 - c3 * p), 1.0 / m1); }
float curve(float nits) {
    if (presses < 0.5) return nits;
    float e = pq_of(nits) / source;
    if (e <= knee) return nits;
    float t = min((e - knee) / (1.0 - knee), 1.0), t2 = t * t, t3 = t2 * t;
    return pq_nit(((2.0 * t3 - 3.0 * t2 + 1.0) * knee + (t3 - 2.0 * t2 + t) * (1.0 - knee) + (-2.0 * t3 + 3.0 * t2) * most) * source);
}
half4 main(half4 color) {
    float3 e = clamp(float3(color.rgb), 0.0, 1.0), light;
    if (hlg > 0.5) {
        float3 low = e * e / 3.0, high = (exp((e - 0.55991073) / 0.17883277) + 0.28466892) / 12.0;
        light = mix(low, high, step(0.5, e));
        float y = dot(light, float3(0.2627, 0.6780, 0.0593));
        light *= 1000.0 * pow(max(y, 1e-6), 0.2);
    } else {
        light = pq_nits(e);
    }
    float3 o = float3x3(1.660491, -0.124550, -0.018151, -0.587641, 1.132900, -0.100579, -0.072850, -0.008349, 1.118730) * light;
    float top = max(o.r, max(o.g, o.b));
    if (top > 0.0) o *= curve(top) / top;
    float y = dot(o, float3(0.2126, 0.7152, 0.0722)), low = min(o.r, min(o.g, o.b));
    if (low < 0.0 && y > 0.0) o = y + (o - y) * (y / (y - low));
    return half4(half3(pow(clamp(o / white, 0.0, 1.0), float3(1.0 / 2.4))), color.a);
}
)";

static sk_sp<SkColorFilter> filter(const mg_frame_planes &p) {
    if (p.transfer != 1 && p.transfer != 2) return nullptr;
    static const SkRuntimeEffect *effect = [] {
        auto made = SkRuntimeEffect::MakeForColorFilter(SkString(shader));
        if (!made.effect) fprintf(stderr, "larkspur graphics: films in HDR: %s\n", made.errorText.c_str());
        return made.effect.release();
    }();
    if (!effect) return nullptr;
    const Curve curve(p);
    const float values[5] = {p.transfer == 2 ? 1.f : 0.f, float(curve.source), float(curve.most), float(curve.knee), curve.presses ? 1.f : 0.f};
    return effect->makeColorFilter(SkData::MakeWithCopy(values, sizeof values));
}
}  // namespace tone

static SkYUVColorSpace matrix_of(const mg_frame_planes &p) {
    // Of 16 bits, 2020 has its own formulas; for the others those of 8 bits are off by less than a step of 8 bits.
    if (p.is_deep && !p.is_shared && p.matrix == 2020) return p.is_full_range ? kBT2020_16bit_Full_SkYUVColorSpace : kBT2020_16bit_Limited_SkYUVColorSpace;
    if (p.is_shared && p.matrix == 2020 && p.shared[0].format != DRM_R8) return p.is_full_range ? kBT2020_10bit_Full_SkYUVColorSpace : kBT2020_10bit_Limited_SkYUVColorSpace;
    switch (p.matrix) {
        case 2020: return p.is_full_range ? kBT2020_8bit_Full_SkYUVColorSpace : kBT2020_8bit_Limited_SkYUVColorSpace;
        case 709: return p.is_full_range ? kRec709_Full_SkYUVColorSpace : kRec709_Limited_SkYUVColorSpace;
        default: return p.is_full_range ? kJPEG_Full_SkYUVColorSpace : kRec601_Limited_SkYUVColorSpace;
    }
}

/* With the graphics chip, which turns it into colours while it draws. */
static sk_sp<SkImage> upload(const mg_frame_planes &p, GrRecordingContext *context, bool mipmaps) {
    const SkISize size{p.width, p.height};
    const auto sub = p.down_x == 1 ? SkYUVAInfo::Subsampling::k444 : p.down_y == 1 ? SkYUVAInfo::Subsampling::k422 : SkYUVAInfo::Subsampling::k420;
    const SkYUVAInfo info(size, p.planes[2] ? SkYUVAInfo::PlaneConfig::kY_U_V : SkYUVAInfo::PlaneConfig::kY_UV, sub, matrix_of(p));
    SkPixmap maps[SkYUVAInfo::kMaxPlanes];
    const int w = (p.width + p.down_x - 1) / p.down_x, h = (p.height + p.down_y - 1) / p.down_y;
    const SkColorType one = p.is_deep ? kA16_unorm_SkColorType : kAlpha_8_SkColorType, two = p.is_deep ? kR16G16_unorm_SkColorType : kR8G8_unorm_SkColorType;
    maps[0] = SkPixmap(SkImageInfo::Make(p.width, p.height, one, kPremul_SkAlphaType), p.planes[0], p.strides[0]);
    for (int i = 1; i < (p.planes[2] ? 3 : 2); i++) {
        maps[i] = SkPixmap(SkImageInfo::Make(w, h, p.planes[2] ? one : two, kPremul_SkAlphaType), p.planes[i], p.strides[i]);
    }
    const auto pixmaps = SkYUVAPixmaps::FromExternalPixmaps(info, maps);
    if (!pixmaps.isValid()) return nullptr;
    return SkImages::TextureFromYUVAPixmaps(context, pixmaps, mipmaps ? skgpu::Mipmapped::kYes : skgpu::Mipmapped::kNo, true, SkColorSpace::MakeSRGB());
}

/* ---- Frames that are on the graphics chip already ---- */

static std::atomic<bool> sharing_failed = false;

/* Textures that Skia borrows, and whose memory is not ours either. */
struct Borrowed {
    GLuint textures[2] = {};
    std::shared_ptr<Owner> owner;
    ~Borrowed() { if (eglGetCurrentContext() != EGL_NO_CONTEXT) glDeleteTextures(2, textures); }
};

static sk_sp<SkImage> borrow(const mg_frame &f, GrRecordingContext *recording) {
    const Sharing &sharing = Sharing::shared();
    GrDirectContext *context = recording->asDirectContext();
    if (!context || !sharing.works() || sharing_failed) return nullptr;
    const mg_frame_planes &p = f.planes;
    auto borrowed = std::make_unique<Borrowed>();
    borrowed->owner = f.owner;
    glGenTextures(2, borrowed->textures);
    GrBackendTexture textures[2];
    bool good = true;
    for (int i = 0; i < 2 && good; i++) {
        const mg_shared_plane &plane = p.shared[i];
        const int w = i ? (p.width + 1) / 2 : p.width, h = i ? (p.height + 1) / 2 : p.height;
        EGLint about[] = {EGL_WIDTH, w, EGL_HEIGHT, h, EGL_LINUX_DRM_FOURCC_EXT, EGLint(plane.format),
                          EGL_DMA_BUF_PLANE0_FD_EXT, plane.fd, EGL_DMA_BUF_PLANE0_OFFSET_EXT, EGLint(plane.offset), EGL_DMA_BUF_PLANE0_PITCH_EXT, EGLint(plane.pitch),
                          EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT, EGLint(plane.modifier & 0xffffffff), EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT, EGLint(plane.modifier >> 32), EGL_NONE};
        if (plane.modifier == DRM_NO_MODIFIER) about[12] = EGL_NONE;
        EGLImageKHR image = sharing.create(eglGetCurrentDisplay(), EGL_NO_CONTEXT, EGL_LINUX_DMA_BUF_EXT, nullptr, about);
        if (image == EGL_NO_IMAGE_KHR) { good = false; break; }
        while (glGetError() != GL_NO_ERROR) {}
        glBindTexture(GL_TEXTURE_2D, borrowed->textures[i]);
        sharing.target(GL_TEXTURE_2D, image);
        good = glGetError() == GL_NO_ERROR;
        sharing.destroy(eglGetCurrentDisplay(), image); // The texture keeps what it needs.
        const bool deep = plane.format == DRM_R16 || plane.format == DRM_GR1616;
        const GrGLenum format = deep ? (i ? 0x822C /* GL_RG16 */ : 0x822A /* GL_R16 */) : (i ? 0x822B /* GL_RG8 */ : 0x8229 /* GL_R8 */);
        textures[i] = GrBackendTextures::MakeGL(w, h, skgpu::Mipmapped::kNo, GrGLTextureInfo{GL_TEXTURE_2D, borrowed->textures[i], format});
    }
    context->resetContext(kTextureBinding_GrGLBackendState);
    sk_sp<SkImage> image;
    if (good) {
        const SkYUVAInfo info({p.width, p.height}, SkYUVAInfo::PlaneConfig::kY_UV, SkYUVAInfo::Subsampling::k420, matrix_of(p));
        const GrYUVABackendTextures all(info, textures, kTopLeft_GrSurfaceOrigin);
        // It is called when Skia has no more use for them, also if this fails.
        if (all.isValid()) image = SkImages::TextureFromYUVATextures(context, all, SkColorSpace::MakeSRGB(), [](void *b) { delete static_cast<Borrowed *>(b); }, borrowed.release());
    }
    if (!image) sharing_failed = true;
    return image;
}

/* Half the size, with everything smaller to choose from: what is far away is drawn from that. */
static sk_sp<SkImage> with_mipmaps(const sk_sp<SkImage> &image, GrRecordingContext *context) {
    const SkImageInfo info = SkImageInfo::Make(std::max(1, image->width() / 2), std::max(1, image->height() / 2), kRGBA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
    const auto surface = SkSurfaces::RenderTarget(context, skgpu::Budgeted::kYes, info, 0, kTopLeft_GrSurfaceOrigin, nullptr, true);
    if (!surface) return nullptr;
    surface->getCanvas()->drawImageRect(image, SkRect::Make(info.dimensions()), SkSamplingOptions(SkFilterMode::kLinear));
    return surface->makeImageSnapshot();
}

/* Skia has the formulas for 8 bits, and for more only those of one kind of film. Ten bits lie in
 * sixteen so that gray is 512 of 1024 and not 128 of 255, a little less. All of it times 256/255
 * is right again, which can be done as well with the colours that come out. */
static sk_sp<SkColorFilter> correction(const mg_frame_planes &p) {
    if (!p.is_shared || p.planes[0] || p.matrix == 2020 || p.shared[0].format != DRM_R16) return nullptr;
    const double kr = p.matrix == 709 ? .2126 : .299, kb = p.matrix == 709 ? .0722 : .114, kg = 1 - kr - kb, k = 256. / 255;
    const double ys = p.is_full_range ? 1 : 255. / 219, cs = p.is_full_range ? 1 : 255. / 224, black = (p.is_full_range ? 0 : 16. / 255) * ys, gray = 128. / 255 * cs;
    const double off[3] = {-black - 2 * (1 - kr) * gray, -black + (2 * (1 - kb) * kb / kg + 2 * (1 - kr) * kr / kg) * gray, -black - 2 * (1 - kb) * gray};
    const auto add = [&](int i) { return float(off[i] * (1 - k)); };
    const float m = float(k), matrix[20] = {m, 0, 0, 0, add(0), 0, m, 0, 0, add(1), 0, 0, m, 0, add(2), 0, 0, 0, 1, 0};
    return SkColorFilters::Matrix(matrix);
}

bool mg_frames_can_be_shared() { return !sharing_failed; }

/* Without one, for films in HDR: of 16 bits, and brought to a usual screen. What is slow
 * is done once for every step of light. */
static void convert_hdr(const mg_frame_planes &p, uint32_t *out) {
    const double kr = p.matrix == 2020 ? .2627 : p.matrix == 709 ? .2126 : .299, kb = p.matrix == 2020 ? .0593 : p.matrix == 709 ? .0722 : .114, kg = 1 - kr - kb;
    const double ys = p.is_full_range ? 1 : 255. / 219, cs = p.is_full_range ? 1 : 255. / 224, black = p.is_full_range ? 0 : 16. / 255;
    const int step = p.planes[2] ? 1 : 2;
    const tone::Curve curve(p);
    for (int y = 0; y < p.height; y++) {
        const auto *light = reinterpret_cast<const uint16_t *>(p.planes[0] + size_t(y) * p.strides[0]);
        const auto *u = reinterpret_cast<const uint16_t *>(p.planes[1] + size_t(y / p.down_y) * p.strides[1]);
        const auto *v = p.planes[2] ? reinterpret_cast<const uint16_t *>(p.planes[2] + size_t(y / p.down_y) * p.strides[2]) : u + 1;
        for (int x = 0; x < p.width; x++) {
            const int c = x / p.down_x * step;
            const double l = (light[x] / 65535. - black) * ys, cu = (u[c] / 65535. - 128. / 255) * cs, cv = (v[c] / 65535. - 128. / 255) * cs;
            double rgb[3] = {l + 2 * (1 - kr) * cv, l - 2 * (1 - kb) * kb / kg * cu - 2 * (1 - kr) * kr / kg * cv, l + 2 * (1 - kb) * cu};
            tone::map(curve, p.transfer, rgb);
            const auto part = [](double v) { return uint32_t(std::lround(v * 255)); };
            *out++ = 0xff000000u | part(rgb[0]) << 16 | part(rgb[1]) << 8 | part(rgb[2]);
        }
    }
}

/* Without one. */
static void convert(const mg_frame_planes &p, uint32_t *out) {
    if (p.is_deep) return convert_hdr(p, out);
    const double kr = p.matrix == 2020 ? .2627 : p.matrix == 709 ? .2126 : .299, kb = p.matrix == 2020 ? .0593 : p.matrix == 709 ? .0722 : .114, kg = 1 - kr - kb;
    const double ys = p.is_full_range ? 1 : 255. / 219, cs = p.is_full_range ? 1 : 255. / 224;
    const auto fixed = [](double v) { return int(std::lround(v * 65536)); };
    const int y1 = fixed(ys), rv = fixed(2 * (1 - kr) * cs), bu = fixed(2 * (1 - kb) * cs), gu = fixed(2 * (1 - kb) * kb / kg * cs), gv = fixed(2 * (1 - kr) * kr / kg * cs);
    const int black = p.is_full_range ? 0 : 16, step = p.planes[2] ? 1 : 2;
    const auto part = [](int v) { return uint32_t(std::clamp(v >> 16, 0, 255)); };
    for (int y = 0; y < p.height; y++) {
        const uint8_t *light = p.planes[0] + size_t(y) * p.strides[0], *u = p.planes[1] + size_t(y / p.down_y) * p.strides[1];
        const uint8_t *v = p.planes[2] ? p.planes[2] + size_t(y / p.down_y) * p.strides[2] : u + 1;
        for (int x = 0; x < p.width; x++) {
            const int c = x / p.down_x * step, l = (light[x] - black) * y1 + 32768, cu = u[c] - 128, cv = v[c] - 128;
            *out++ = 0xff000000u | part(l + rv * cv) << 16 | part(l - gu * cu - gv * cv) << 8 | part(l + bu * cu);
        }
    }
}

mg_frame *mg_frame_create(const mg_frame_planes *p, void (*release)(void *), void *owner) {
    const bool good = p->width > 0 && p->height > 0 && p->width <= 16384 && p->height <= 16384 && (p->is_shared ? p->load != nullptr : p->planes[0] && p->planes[1]) &&
                      (p->down_x == 1 || p->down_x == 2) && (p->down_y == 1 || p->down_y == 2) && p->down_y <= p->down_x;
    if (!good) return nullptr;
    auto *frame = new mg_frame{.planes = *p, .owner = std::make_shared<Owner>(release, owner), .image = nullptr};
    return frame;
}
void mg_frame_destroy(mg_frame *frame) { delete frame; }

void mg_frame_read(mg_frame *frame, uint32_t *pixels) { if (frame->load()) convert(frame->planes, pixels); }

void mg_canvas_draw_frame(mg_canvas *c, mg_frame *f, mg_rect rect, float radius) {
    const mg_frame_planes &p = f->planes;
    auto *canvas = c->sk();
    GrRecordingContext *context = canvas->recordingContext();
    const int turns = ((p.turns % 4) + 4) % 4;
    const float w = float(turns % 2 ? p.height : p.width), h = float(turns % 2 ? p.width : p.height);
    // Much smaller than it is, every pixel has to count, or fine lines flicker.
    const SkMatrix all = canvas->getTotalMatrix();
    const bool mipmaps = rect.width * all.getScaleX() < w * 0.6f;
    if (f->image && (f->context != context || (context && !f->image->isValid(context->asRecorder())))) f->image.reset();
    if (!f->image || (mipmaps && !f->has_mipmaps)) {
        f->image = nullptr;
        if (context && p.is_shared) {
            f->image = borrow(*f, context);
            if (f->image && mipmaps) if (auto smaller = with_mipmaps(f->image, context)) f->image = smaller;
        }
        if (!f->image && !f->load()) return;
        if (!f->image && context) f->image = upload(p, context, mipmaps);
        f->context = context, f->has_mipmaps = mipmaps;
        if (!f->image) {
            SkBitmap bitmap;
            if (!bitmap.tryAllocPixels(SkImageInfo::Make(p.width, p.height, kBGRA_8888_SkColorType, kOpaque_SkAlphaType, SkColorSpace::MakeSRGB()))) return;
            convert(p, bitmap.getAddr32(0, 0));
            bitmap.setImmutable();
            f->image = SkImages::RasterFromBitmap(bitmap);
            if (f->image && mipmaps) f->image = f->image->withDefaultMipmaps();
        }
        if (!f->image) return;
    }
    const SkRect to = to_sk(rect);
    canvas->save();
    if (radius > 0) canvas->clipRRect(SkRRect::MakeRectXY(to, radius, radius), true);
    canvas->translate(to.x(), to.y());
    canvas->scale(to.width() / w, to.height() / h);
    // A quarter turn clockwise puts the top of the picture at the right.
    if (turns == 1) canvas->translate(w, 0);
    if (turns == 2) canvas->translate(w, h);
    if (turns == 3) canvas->translate(0, h);
    canvas->rotate(90.f * float(turns));
    SkPaint paint;
    // Of 16 bits in memory, the processor has done that already.
    sk_sp<SkColorFilter> colours = correction(p);
    if (f->image->isTextureBacked() || !p.is_deep) if (auto hdr = tone::filter(p)) colours = colours ? hdr->makeComposed(colours) : hdr;
    paint.setColorFilter(colours);
    canvas->drawImageRect(f->image, SkRect::MakeIWH(SkScalar(p.width), SkScalar(p.height)), SkSamplingOptions(SkFilterMode::kLinear, mipmaps ? SkMipmapMode::kLinear : SkMipmapMode::kNone), &paint);
    canvas->restore();
}
