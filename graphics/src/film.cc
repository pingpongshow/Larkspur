#include <algorithm>
#include <cmath>

#include "canvas.h"
#include "include/core/SkBitmap.h"
#include "include/core/SkImage.h"
#include "include/core/SkMatrix.h"
#include "include/core/SkYUVAPixmaps.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/GrRecordingContext.h"
#include "include/gpu/ganesh/SkImageGanesh.h"

struct mg_frame {
    mg_frame_planes planes;
    void (*release)(void *);
    void *owner;
    // What has been made of it for drawing: on the graphics chip, or in memory.
    GrRecordingContext *context = nullptr;
    bool has_mipmaps = false;
    sk_sp<SkImage> image;

    ~mg_frame() { if (release) release(owner); }
};

static SkYUVColorSpace matrix_of(const mg_frame_planes &p) {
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
    maps[0] = SkPixmap(SkImageInfo::Make(p.width, p.height, kAlpha_8_SkColorType, kPremul_SkAlphaType), p.planes[0], p.strides[0]);
    for (int i = 1; i < (p.planes[2] ? 3 : 2); i++) {
        maps[i] = SkPixmap(SkImageInfo::Make(w, h, p.planes[2] ? kAlpha_8_SkColorType : kR8G8_unorm_SkColorType, kPremul_SkAlphaType), p.planes[i], p.strides[i]);
    }
    const auto pixmaps = SkYUVAPixmaps::FromExternalPixmaps(info, maps);
    if (!pixmaps.isValid()) return nullptr;
    return SkImages::TextureFromYUVAPixmaps(context, pixmaps, mipmaps ? skgpu::Mipmapped::kYes : skgpu::Mipmapped::kNo, true, SkColorSpace::MakeSRGB());
}

/* Without one. */
static void convert(const mg_frame_planes &p, uint32_t *out) {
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
    const bool good = p->width > 0 && p->height > 0 && p->width <= 16384 && p->height <= 16384 && p->planes[0] && p->planes[1] &&
                      (p->down_x == 1 || p->down_x == 2) && (p->down_y == 1 || p->down_y == 2) && p->down_y <= p->down_x;
    if (!good) return nullptr;
    auto *frame = new mg_frame{.planes = *p, .release = release, .owner = owner, .image = nullptr};
    return frame;
}
void mg_frame_destroy(mg_frame *frame) { delete frame; }

void mg_frame_read(const mg_frame *frame, uint32_t *pixels) { convert(frame->planes, pixels); }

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
        f->image = context ? upload(p, context, mipmaps) : nullptr;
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
    canvas->drawImageRect(f->image, SkRect::MakeIWH(p.width, p.height), SkSamplingOptions(SkFilterMode::kLinear, mipmaps ? SkMipmapMode::kLinear : SkMipmapMode::kNone));
    canvas->restore();
}
