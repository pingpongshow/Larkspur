/* Pictures that another program draws again and again, such as pages of a browser. */
#include "canvas.h"
#include "sharing.h"

#include <algorithm>
#include <memory>
#include <vector>

#include "include/core/SkCanvas.h"
#include "include/core/SkColorSpace.h"
#include "include/core/SkImage.h"
#include "include/core/SkPixmap.h"
#include "include/gpu/ganesh/GrBackendSurface.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/GrRecordingContext.h"
#include "include/gpu/ganesh/SkImageGanesh.h"
#include "include/gpu/ganesh/gl/GrGLBackendSurface.h"
#include "include/gpu/ganesh/gl/GrGLTypes.h"

static constexpr uint32_t code(char a, char b, char c, char d) { return uint32_t(a) | uint32_t(b) << 8 | uint32_t(c) << 16 | uint32_t(d) << 24; }
static constexpr uint32_t kWithout = code('X', 'R', '2', '4'), kWith = code('A', 'R', '2', '4'); // Alpha.

struct mg_sheet {
    int32_t width, height;
    uint32_t format;
    std::vector<mg_shared_plane> planes;
    /* Stays the same while its content changes. Belongs to the context it was made in. */
    GLuint texture = 0;
    EGLContext context = EGL_NO_CONTEXT;
    sk_sp<SkImage> image;

    void forget() {
        image = nullptr;
        if (texture && eglGetCurrentContext() == context) glDeleteTextures(1, &texture);
        texture = 0;
    }
    ~mg_sheet() { forget(); }
};

mg_sheet *mg_sheet_create(int32_t width, int32_t height, uint32_t format, const mg_shared_plane *planes, int32_t count) {
    if (width <= 0 || height <= 0 || width > 16384 || height > 16384 || count < 0 || count > 4) return nullptr;
    if (count && format != kWithout && format != kWith) return nullptr;
    return new mg_sheet{width, height, format, std::vector<mg_shared_plane>(planes, planes + count), 0, EGL_NO_CONTEXT, nullptr};
}
void mg_sheet_destroy(mg_sheet *sheet) { delete sheet; }

void mg_sheet_set_pixels(mg_sheet *sheet, const void *pixels, size_t stride) {
    const SkPixmap all(SkImageInfo::Make(sheet->width, sheet->height, kBGRA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB()), pixels, stride);
    sheet->image = SkImages::RasterFromPixmapCopy(all);
}

static bool bring(mg_sheet &s, GrDirectContext *gpu) {
    const Sharing &sharing = Sharing::shared();
    if (!sharing.works()) return false;
    if (s.texture && s.context != eglGetCurrentContext()) s.texture = 0, s.image = nullptr; // It went with its context.
    if (s.image) return true;
    static constexpr EGLint kFile[4] = {EGL_DMA_BUF_PLANE0_FD_EXT, EGL_DMA_BUF_PLANE1_FD_EXT, EGL_DMA_BUF_PLANE2_FD_EXT, EGL_DMA_BUF_PLANE3_FD_EXT};
    static constexpr EGLint kOffset[4] = {EGL_DMA_BUF_PLANE0_OFFSET_EXT, EGL_DMA_BUF_PLANE1_OFFSET_EXT, EGL_DMA_BUF_PLANE2_OFFSET_EXT, EGL_DMA_BUF_PLANE3_OFFSET_EXT};
    static constexpr EGLint kPitch[4] = {EGL_DMA_BUF_PLANE0_PITCH_EXT, EGL_DMA_BUF_PLANE1_PITCH_EXT, EGL_DMA_BUF_PLANE2_PITCH_EXT, EGL_DMA_BUF_PLANE3_PITCH_EXT};
    static constexpr EGLint kLow[4] = {EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT, EGL_DMA_BUF_PLANE1_MODIFIER_LO_EXT, EGL_DMA_BUF_PLANE2_MODIFIER_LO_EXT, EGL_DMA_BUF_PLANE3_MODIFIER_LO_EXT};
    static constexpr EGLint kHigh[4] = {EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT, EGL_DMA_BUF_PLANE1_MODIFIER_HI_EXT, EGL_DMA_BUF_PLANE2_MODIFIER_HI_EXT, EGL_DMA_BUF_PLANE3_MODIFIER_HI_EXT};
    std::vector<EGLint> about{EGL_WIDTH, s.width, EGL_HEIGHT, s.height, EGL_LINUX_DRM_FOURCC_EXT, EGLint(s.format)};
    for (size_t i = 0; i < s.planes.size(); i++) {
        const mg_shared_plane &p = s.planes[i];
        about.insert(about.end(), {kFile[i], p.fd, kOffset[i], EGLint(p.offset), kPitch[i], EGLint(p.pitch)});
        if (p.modifier != DRM_NO_MODIFIER) about.insert(about.end(), {kLow[i], EGLint(p.modifier & 0xffffffff), kHigh[i], EGLint(p.modifier >> 32)});
    }
    about.push_back(EGL_NONE);
    EGLImageKHR picture = sharing.create(eglGetCurrentDisplay(), EGL_NO_CONTEXT, EGL_LINUX_DMA_BUF_EXT, nullptr, about.data());
    if (picture == EGL_NO_IMAGE_KHR) return false;
    while (glGetError() != GL_NO_ERROR) {}
    s.context = eglGetCurrentContext();
    glGenTextures(1, &s.texture);
    glBindTexture(GL_TEXTURE_2D, s.texture);
    sharing.target(GL_TEXTURE_2D, picture);
    const bool good = glGetError() == GL_NO_ERROR;
    sharing.destroy(eglGetCurrentDisplay(), picture); // The texture keeps what it needs.
    gpu->resetContext(kTextureBinding_GrGLBackendState);
    if (good) {
        const auto texture = GrBackendTextures::MakeGL(s.width, s.height, skgpu::Mipmapped::kNo, GrGLTextureInfo{GL_TEXTURE_2D, s.texture, 0x8058 /* GL_RGBA8 */});
        s.image = SkImages::BorrowTextureFrom(gpu, texture, kTopLeft_GrSurfaceOrigin, kRGBA_8888_SkColorType, s.format == kWith ? kPremul_SkAlphaType : kOpaque_SkAlphaType, SkColorSpace::MakeSRGB());
    }
    if (!s.image) s.forget();
    return s.image != nullptr;
}

bool mg_canvas_draw_sheet(mg_canvas *c, mg_sheet *sheet, mg_rect from, mg_rect to, float opacity) {
    SkCanvas *canvas = c->sk();
    if (!sheet->planes.empty()) {
        GrRecordingContext *recording = canvas->recordingContext();
        GrDirectContext *gpu = recording ? recording->asDirectContext() : nullptr;
        if (!gpu || !bring(*sheet, gpu)) return false;
    }
    if (!sheet->image) return false;
    SkPaint paint;
    paint.setAlphaf(std::clamp(opacity, 0.f, 1.f));
    // Pixel by pixel it has to stay as sharp as it is.
    const SkMatrix m = canvas->getTotalMatrix();
    const bool same = std::fabs(to.width * m.getScaleX() - from.width) < 0.01f && std::fabs(to.height * m.getScaleY() - from.height) < 0.01f && m.isScaleTranslate();
    canvas->drawImageRect(sheet->image, to_sk(from), to_sk(to), SkSamplingOptions(same ? SkFilterMode::kNearest : SkFilterMode::kLinear), &paint, SkCanvas::kStrict_SrcRectConstraint);
    return true;
}

int32_t mg_sheet_formats(uint32_t *formats, uint64_t *modifiers, int32_t most) {
    const EGLDisplay display = eglGetCurrentDisplay();
    if (eglGetCurrentContext() == EGL_NO_CONTEXT || !Sharing::shared().works()) return 0;
    const auto query = reinterpret_cast<PFNEGLQUERYDMABUFMODIFIERSEXTPROC>(eglGetProcAddress("eglQueryDmaBufModifiersEXT"));
    int32_t count = 0;
    for (const uint32_t format : {kWith, kWithout}) {
        EGLint n = 0;
        // Drivers that know no layouts by name, as in virtual machines, choose one themselves.
        if (query && (!query(display, EGLint(format), 0, nullptr, nullptr, &n) || n == 0) && count < most) formats[count] = format, modifiers[count++] = DRM_NO_MODIFIER;
        if (!query || n == 0) continue;
        std::vector<EGLuint64KHR> all(static_cast<size_t>(n));
        std::vector<EGLBoolean> outside(static_cast<size_t>(n)); // Those can't be used as any other texture.
        if (!query(display, EGLint(format), n, all.data(), outside.data(), &n)) continue;
        for (int i = 0; i < n && count < most; i++) if (!outside[size_t(i)]) formats[count] = format, modifiers[count++] = all[size_t(i)];
    }
    return count;
}

const char *mg_sheet_device() {
    const auto about = reinterpret_cast<PFNEGLQUERYDISPLAYATTRIBEXTPROC>(eglGetProcAddress("eglQueryDisplayAttribEXT"));
    const auto name = reinterpret_cast<PFNEGLQUERYDEVICESTRINGEXTPROC>(eglGetProcAddress("eglQueryDeviceStringEXT"));
    EGLAttrib device = 0;
    if (eglGetCurrentContext() == EGL_NO_CONTEXT || !about || !name || !about(eglGetCurrentDisplay(), EGL_DEVICE_EXT, &device)) return nullptr;
    return name(reinterpret_cast<EGLDeviceEXT>(device), EGL_DRM_RENDER_NODE_FILE_EXT);
}
