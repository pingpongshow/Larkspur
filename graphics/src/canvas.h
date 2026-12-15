#pragma once
#include "include/core/SkCanvas.h"
#include "include/core/SkColorSpace.h"
#include "include/core/SkFontMgr.h"
#include "include/core/SkRRect.h"
#include "include/core/SkRegion.h"
#include "include/core/SkSurface.h"
#include "larkspur_graphics.h"

struct mg_canvas {
    sk_sp<SkSurface> surface;
    // A page of a PDF document has a canvas but no surface.
    SkCanvas *direct = nullptr;
    SkCanvas *sk() const { return direct ? direct : surface->getCanvas(); }
};

inline SkRect to_sk(mg_rect r) { return SkRect::MakeXYWH(r.x, r.y, r.width, r.height); }
inline SkColor4f to_sk(mg_color c) { return {c.r, c.g, c.b, c.a}; }

// All fonts there are.
sk_sp<SkFontMgr> font_manager();

// Text is antialiased in grey: subpixel colour fringes break under animation,
// transparency and rotated screens.
inline SkSurfaceProps surface_props() { return SkSurfaceProps(0, kUnknown_SkPixelGeometry); }
