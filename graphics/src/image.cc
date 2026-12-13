#include <dlfcn.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <string_view>
#include <vector>

#include "canvas.h"
#include "include/codec/SkCodec.h"
#include "include/codec/SkEncodedOrigin.h"
#include "include/codec/SkJpegDecoder.h"
#include "include/codec/SkPngDecoder.h"
#include "include/codec/SkWebpDecoder.h"
#include "include/core/SkBitmap.h"
#include "include/core/SkColorFilter.h"
#include "include/core/SkData.h"
#include "include/core/SkImage.h"
#include "include/core/SkDataTable.h"
#include "include/core/SkPixmap.h"
#include "include/core/SkStream.h"
#include "include/encode/SkPngEncoder.h"

struct mg_image { sk_sp<SkImage> image; };

static constexpr int kLargest = 4096;
static SkImageInfo info_for(int width, int height) {
    return SkImageInfo::Make(width, height, kBGRA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
}
static const SkSamplingOptions kSmooth(SkFilterMode::kLinear, SkMipmapMode::kLinear);

static mg_image *finish(const SkBitmap &bitmap) {
    SkBitmap still = bitmap;
    still.setImmutable(); // So that it is not copied.
    auto image = SkImages::RasterFromBitmap(still);
    // Smaller versions are kept with it; pictures are mostly drawn smaller.
    if (image) image = image->withDefaultMipmaps();
    return image ? new mg_image{std::move(image)} : nullptr;
}

// SVG as the Linux desktops draw it. The library is loaded only when there is a
// picture for it, as it brings others along that most apps never need.
namespace {
struct Svg {
    struct Rectangle { double x, y, width, height; };
    void *(*open)(const uint8_t *, size_t, void **) = nullptr;
    int (*render)(void *, void *, const Rectangle *, void **) = nullptr;
    void (*unref)(void *) = nullptr;
    void *(*surface_for)(unsigned char *, int, int, int, int) = nullptr;
    void (*surface_flush)(void *) = nullptr;
    void (*surface_destroy)(void *) = nullptr;
    void *(*create)(void *) = nullptr;
    void (*destroy)(void *) = nullptr;
    void (*free_error)(void *) = nullptr;
    bool ready = false;

    Svg() {
        void *rsvg = dlopen("librsvg-2.so.2", RTLD_NOW | RTLD_LOCAL), *cairo = dlopen("libcairo.so.2", RTLD_NOW | RTLD_LOCAL);
        void *gobject = dlopen("libgobject-2.0.so.0", RTLD_NOW | RTLD_LOCAL), *glib = dlopen("libglib-2.0.so.0", RTLD_NOW | RTLD_LOCAL);
        if (!rsvg || !cairo || !gobject || !glib) return;
        auto find = [](void *library, const char *name, auto &function) {
            function = reinterpret_cast<std::remove_reference_t<decltype(function)>>(dlsym(library, name));
            return function != nullptr;
        };
        ready = find(rsvg, "rsvg_handle_new_from_data", open) && find(rsvg, "rsvg_handle_render_document", render) &&
                find(gobject, "g_object_unref", unref) && find(glib, "g_error_free", free_error) &&
                find(cairo, "cairo_image_surface_create_for_data", surface_for) && find(cairo, "cairo_surface_flush", surface_flush) &&
                find(cairo, "cairo_surface_destroy", surface_destroy) && find(cairo, "cairo_create", create) &&
                find(cairo, "cairo_destroy", destroy);
    }
};
} // namespace

static mg_image *load_svg(const SkData &data, int width, int height) {
    static const Svg svg;
    if (!svg.ready) return nullptr;
    void *error = nullptr;
    void *handle = svg.open(data.bytes(), data.size(), &error);
    if (!handle) {
        if (error) svg.free_error(error);
        return nullptr;
    }
    SkBitmap bitmap;
    bool drawn = false;
    if (bitmap.tryAllocPixels(info_for(width, height))) {
        bitmap.eraseColor(SK_ColorTRANSPARENT);
        // Both use premultiplied BGRA on the processors we support.
        void *surface = svg.surface_for(static_cast<unsigned char *>(bitmap.getPixels()), 0, width, height, int(bitmap.rowBytes()));
        void *cairo = svg.create(surface);
        Svg::Rectangle area{0, 0, double(width), double(height)};
        drawn = svg.render(handle, cairo, &area, &error);
        if (error) svg.free_error(error);
        svg.destroy(cairo);
        svg.surface_flush(surface);
        svg.surface_destroy(surface);
    }
    svg.unref(handle);
    return drawn ? finish(bitmap) : nullptr;
}

static bool looks_like_svg(const SkData &data) {
    std::string_view start(reinterpret_cast<const char *>(data.bytes()), std::min<size_t>(data.size(), 4096));
    return start.find("<svg") != start.npos || start.substr(0, 2) == "\x1f\x8b" ||
           (start.find("<?xml") != start.npos && start.find("<!DOCTYPE svg") != start.npos);
}

mg_image *mg_image_load(const char *path, int32_t width, int32_t height) {
    if (width <= 0 || height <= 0) return nullptr;
    width = std::min(width, kLargest), height = std::min(height, kLargest);
    auto data = SkData::MakeFromFileName(path);
    if (!data || data->size() == 0) return nullptr;
    static constexpr SkCodecs::Decoder decoders[3] = {
        {"png", SkPngDecoder::IsPng, SkPngDecoder::Decode},
        {"jpeg", SkJpegDecoder::IsJpeg, SkJpegDecoder::Decode},
        {"webp", SkWebpDecoder::IsWebp, SkWebpDecoder::Decode},
    };
    auto codec = SkCodec::MakeFromStream(SkMemoryStream::Make(data), decoders);
    if (!codec) return looks_like_svg(*data) ? load_svg(*data, width, height) : nullptr;

    // A camera may have been held sideways.
    SkEncodedOrigin origin = codec->getOrigin();
    bool turned = SkEncodedOriginSwapsWidthHeight(origin);
    SkISize full = codec->dimensions(), seen = turned ? SkISize{full.height(), full.width()} : full;
    if (full.isEmpty()) return nullptr;
    float fit = std::min({1.f, float(width) / seen.width(), float(height) / seen.height()});
    // Large photos are read at a smaller size if the format can do that.
    SkISize read = codec->getScaledDimensions(std::min(1.f, fit));
    if (int64_t(read.width()) * read.height() > 120'000'000) return nullptr;
    SkBitmap source;
    auto wanted = info_for(read.width(), read.height());
    if (!source.tryAllocPixels(wanted)) return nullptr;
    auto result = codec->getPixels(wanted, source.getPixels(), source.rowBytes());
    if (result != SkCodec::kSuccess && result != SkCodec::kIncompleteInput) return nullptr;
    if (fit == 1 && read == full && origin == kTopLeft_SkEncodedOrigin) return finish(source);

    int w = std::max(1, int(std::lround(seen.width() * fit))), h = std::max(1, int(std::lround(seen.height() * fit)));
    SkBitmap out;
    if (!out.tryAllocPixels(info_for(w, h))) return nullptr;
    out.eraseColor(SK_ColorTRANSPARENT);
    source.setImmutable();
    auto image = SkImages::RasterFromBitmap(source)->withDefaultMipmaps();
    SkCanvas canvas(out);
    int rw = turned ? read.height() : read.width(), rh = turned ? read.width() : read.height();
    canvas.scale(float(w) / rw, float(h) / rh);
    canvas.concat(SkEncodedOriginToMatrix(origin, rw, rh));
    canvas.drawImage(image, 0, 0, kSmooth);
    return finish(out);
}

mg_image *mg_image_create(const void *pixels, int32_t width, int32_t height, size_t stride) {
    if (!pixels || width <= 0 || height <= 0 || width > kLargest || height > kLargest) return nullptr;
    SkBitmap bitmap;
    if (!bitmap.tryAllocPixels(info_for(width, height))) return nullptr;
    return bitmap.writePixels(SkPixmap(bitmap.info(), pixels, stride)) ? finish(bitmap) : nullptr;
}

void mg_image_destroy(mg_image *image) { delete image; }
void mg_image_get_size(const mg_image *image, int32_t *width, int32_t *height) {
    *width = image->image->width(), *height = image->image->height();
}

void mg_canvas_draw_image(mg_canvas *c, const mg_image *image, mg_rect rect, float radius, float opacity, float shade) {
    SkPaint paint;
    paint.setAlphaf(std::clamp(opacity, 0.f, 1.f));
    if (shade > 0) {
        SkColor4f black{0, 0, 0, std::min(shade, 1.f)};
        paint.setColorFilter(SkColorFilters::Blend(black, nullptr, SkBlendMode::kSrcATop));
    }
    SkRect to = to_sk(rect);
    if (radius > 0) {
        c->sk()->save();
        c->sk()->clipRRect(SkRRect::MakeRectXY(to, radius, radius), true);
    }
    c->sk()->drawImageRect(image->image, to, kSmooth, &paint);
    if (radius > 0) c->sk()->restore();
}

bool mg_image_save(const mg_image *image, const char *path, const char *const *texts, int32_t count) {
    SkPixmap pixels;
    if (!image->image->peekPixels(&pixels)) return false;
    std::vector<size_t> sizes;
    for (int32_t i = 0; i < count * 2; i++) sizes.push_back(strlen(texts[i]) + 1);
    SkPngEncoder::Options options;
    options.fZLibLevel = 4; // Hardly larger than the best, and much faster.
    if (count > 0) options.fComments = SkDataTable::MakeCopyArrays(reinterpret_cast<const void *const *>(texts), sizes.data(), count * 2);
    SkFILEWStream file(path);
    if (!file.isValid() || !SkPngEncoder::Encode(&file, pixels, options)) return false;
    file.fsync();
    return true;
}
