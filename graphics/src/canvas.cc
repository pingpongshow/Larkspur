#include "canvas.h"

#include <algorithm>

#include "include/core/SkBlurTypes.h"
#include "include/core/SkMaskFilter.h"
#include "include/core/SkPath.h"
#include "include/effects/SkImageFilters.h"
#include "include/effects/SkGradient.h"
#include "include/utils/SkParsePath.h"

static SkPaint paint_for(mg_color color) {
    SkPaint paint(to_sk(color));
    paint.setAntiAlias(true);
    return paint;
}

static SkRRect rounded(SkRect rect, float radius) {
    radius = std::clamp(radius, 0.f, std::max(0.f, std::min(rect.width(), rect.height()) / 2));
    return SkRRect::MakeRectXY(rect, radius, radius);
}

mg_canvas *mg_canvas_create_raster(void *pixels, int32_t width, int32_t height, size_t stride) {
    if (!pixels || width <= 0 || height <= 0) return nullptr;
    auto info = SkImageInfo::Make(width, height, kBGRA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
    auto props = surface_props();
    auto surface = SkSurfaces::WrapPixels(info, pixels, stride, &props);
    return surface ? new mg_canvas{std::move(surface)} : nullptr;
}

void mg_canvas_destroy(mg_canvas *c) { delete c; }
void mg_canvas_save(mg_canvas *c) { c->sk()->save(); }
void mg_canvas_restore(mg_canvas *c) { c->sk()->restore(); }
void mg_canvas_translate(mg_canvas *c, float x, float y) { c->sk()->translate(x, y); }
void mg_canvas_scale(mg_canvas *c, float x, float y) { c->sk()->scale(x, y); }
void mg_canvas_rotate(mg_canvas *c, float degrees) { c->sk()->rotate(degrees); }
void mg_canvas_clear(mg_canvas *c, mg_color color) { c->sk()->clear(to_sk(color)); }

void mg_canvas_clip(mg_canvas *c, mg_rect rect, float radius) {
    if (radius > 0) c->sk()->clipRRect(rounded(to_sk(rect), radius), true);
    else c->sk()->clipRect(to_sk(rect), true);
}

void mg_canvas_clip_pixels(mg_canvas *c, mg_irect r) {
    // A region is always in pixels, whatever the current transform.
    c->sk()->clipRegion(SkRegion(SkIRect::MakeXYWH(r.x, r.y, r.width, r.height)));
}

void mg_canvas_fill(mg_canvas *c, mg_rect rect, float radius, mg_color color) {
    if (radius > 0) c->sk()->drawRRect(rounded(to_sk(rect), radius), paint_for(color));
    else c->sk()->drawRect(to_sk(rect), paint_for(color));
}

void mg_canvas_stroke(mg_canvas *c, mg_rect rect, float radius, float width, mg_color color) {
    // Filling between two outlines keeps thin lines exact at any scale.
    SkRect outer = to_sk(rect), inner = outer.makeInset(width, width);
    if (inner.isEmpty()) return mg_canvas_fill(c, rect, radius, color);
    c->sk()->drawDRRect(rounded(outer, radius), rounded(inner, std::max(0.f, radius - width)), paint_for(color));
}

void mg_canvas_line(mg_canvas *c, float x0, float y0, float x1, float y1, float width, mg_color color) {
    SkPaint paint = paint_for(color);
    paint.setStrokeWidth(width);
    paint.setStrokeCap(SkPaint::kRound_Cap);
    c->sk()->drawLine(x0, y0, x1, y1, paint);
}

void mg_canvas_shadow(mg_canvas *c, mg_rect rect, float radius, float blur, mg_color color) {
    SkPaint paint = paint_for(color);
    if (blur > 0) paint.setMaskFilter(SkMaskFilter::MakeBlur(kNormal_SkBlurStyle, blur / 2));
    c->sk()->drawRRect(rounded(to_sk(rect), radius), paint);
}

struct mg_path { SkPath path; };

mg_path *mg_path_create(const char *svg) {
    auto path = SkParsePath::FromSVGString(svg);
    return path ? new mg_path{*path} : nullptr;
}
void mg_path_destroy(mg_path *p) { delete p; }
void mg_canvas_fill_path(mg_canvas *c, const mg_path *p, mg_color color) { c->sk()->drawPath(p->path, paint_for(color)); }
void mg_canvas_stroke_path(mg_canvas *c, const mg_path *p, float width, mg_color color) {
    SkPaint paint = paint_for(color);
    paint.setStyle(SkPaint::kStroke_Style);
    paint.setStrokeWidth(width);
    paint.setStrokeCap(SkPaint::kRound_Cap);
    paint.setStrokeJoin(SkPaint::kRound_Join);
    c->sk()->drawPath(p->path, paint);
}

static SkPaint gradient(SkRect area, mg_color top, mg_color bottom) {
    SkPaint paint;
    paint.setAntiAlias(true);
    paint.setDither(true);
    const SkPoint ends[2] = {{area.left(), area.top()}, {area.left(), area.bottom()}};
    const SkColor4f colors[2] = {to_sk(top), to_sk(bottom)};
    paint.setShader(SkShaders::LinearGradient(ends, SkGradient({colors, SkTileMode::kClamp}, {})));
    return paint;
}
void mg_canvas_fill_gradient(mg_canvas *c, mg_rect rect, float radius, mg_color top, mg_color bottom) {
    c->sk()->drawRRect(rounded(to_sk(rect), radius), gradient(to_sk(rect), top, bottom));
}
void mg_canvas_fill_path_gradient(mg_canvas *c, const mg_path *p, mg_color top, mg_color bottom) {
    c->sk()->drawPath(p->path, gradient(p->path.getBounds(), top, bottom));
}
void mg_canvas_save_group(mg_canvas *c, float opacity) {
    c->sk()->saveLayerAlphaf(nullptr, std::clamp(opacity, 0.f, 1.f));
}
void mg_canvas_save_shadow(mg_canvas *c, float y, float blur, mg_color color) {
    SkPaint paint;
    blur = std::clamp(blur, 0.f, 64.f);
    paint.setImageFilter(SkImageFilters::DropShadow(0, y, blur, blur, to_sk(color), SkColorSpace::MakeSRGB(), nullptr));
    c->sk()->saveLayer(nullptr, &paint);
}

void mg_canvas_blur(mg_canvas *c, mg_rect rect, float radius, float amount) {
    const SkRect area = to_sk(rect);
    // Beyond the edge it goes on with what is at the edge, or a dark rim would show.
    const auto blur = SkImageFilters::Blur(amount, amount, SkTileMode::kClamp, nullptr);
    c->sk()->save();
    c->sk()->clipRRect(SkRRect::MakeRectXY(area, radius, radius), true);
    c->sk()->saveLayer(SkCanvas::SaveLayerRec(&area, nullptr, blur.get(), 0));
    c->sk()->restore();
    c->sk()->restore();
}
