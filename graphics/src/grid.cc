// Characters in a grid of equal cells, as a terminal shows them. Everything sits
// on whole pixels, and lines and blocks are drawn here, not taken from a font,
// so that they meet without gaps.
#include "canvas.h"

#include <fontconfig/fontconfig.h>
#include <unicode/uchar.h>
#include <unicode/unorm2.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <set>
#include <string>
#include <unordered_map>
#include <vector>

#include "include/core/SkFont.h"
#include "include/core/SkFontMetrics.h"
#include "include/core/SkFontMgr.h"
#include "include/core/SkPathBuilder.h"
#include "include/core/SkTypeface.h"

namespace {

struct Glyph {
    uint16_t font; // Index into fonts.
    SkGlyphID id;
    float x; // Within its cells.
};

// Arms of the box drawing characters from U+2500: up, right, down, left. 1 is a
// light line, 2 a heavy one, 3 a double one. Others are drawn one by one.
constexpr char arms[] =
    "0101" "0202" "1010" "2020" "...." "...." "...." "...." "...." "...." "...." "...." "0110" "0210" "0120" "0220" // 250x
    "0011" "0012" "0021" "0022" "1100" "1200" "2100" "2200" "1001" "1002" "2001" "2002" "1110" "1210" "2110" "1120" // 251x
    "2120" "2210" "1220" "2220" "1011" "1012" "2011" "1021" "2021" "2012" "1022" "2022" "0111" "0112" "0211" "0212" // 252x
    "0121" "0122" "0221" "0222" "1101" "1102" "1201" "1202" "2101" "2102" "2201" "2202" "1111" "1112" "1211" "1212" // 253x
    "2111" "1121" "2121" "2112" "2211" "1122" "1221" "2212" "1222" "2122" "2221" "2222" "...." "...." "...." "...." // 254x
    "0303" "3030" "0310" "0130" "0330" "0013" "0031" "0033" "1300" "3100" "3300" "1003" "3001" "3003" "1310" "3130" // 255x
    "3330" "1013" "3031" "3033" "0313" "0131" "0333" "1303" "3101" "3303" "1313" "3131" "3333" "...." "...." "...." // 256x
    "...." "...." "...." "...." "0001" "1000" "0100" "0010" "0002" "2000" "0200" "0020" "0201" "1020" "0102" "2010"; // 257x
static_assert(sizeof arms == 128 * 4 + 1);

// Quarters of U+2596 to U+259F: 1 top left, 2 top right, 4 bottom left, 8 bottom right.
constexpr int quarters[] = {4, 8, 1, 1 | 4 | 8, 1 | 8, 1 | 2 | 4, 1 | 2 | 8, 2, 2 | 4, 2 | 4 | 8};

bool is_drawn(uint32_t c) { return (c >= 0x2500 && c <= 0x259F) || (c >= 0x2800 && c <= 0x28FF) || (c >= 0xE0B0 && c <= 0xE0B3); }

} // namespace

struct mg_grid_font {
    std::string family;
    float size, scale;
    int width, height, baseline; // In pixels.
    int light, heavy;
    mg_grid_metrics metrics;
    std::array<uint16_t, 4> styles; // Plain, bold, slanted, both.
    std::vector<SkFont> fonts;
    std::unordered_map<uint64_t, Glyph> glyphs;

    uint16_t add(sk_sp<SkTypeface> face, float at, SkFontStyle wanted) {
        for (size_t i = 0; i < fonts.size(); i++) {
            if (fonts[i].getTypeface() == face.get() && fonts[i].getSize() == at) return static_cast<uint16_t>(i);
        }
        SkFont font(face, at);
        font.setSubpixel(true);
        font.setHinting(SkFontHinting::kNone);
        font.setEdging(SkFont::Edging::kAntiAlias);
        // Where a font has no bold or slanted letters, make them.
        if (wanted.weight() >= 600 && !face->isBold()) font.setEmbolden(true);
        if (wanted.slant() != SkFontStyle::kUpright_Slant && !face->isItalic()) font.setSkewX(-0.2f);
        fonts.push_back(font);
        return static_cast<uint16_t>(fonts.size() - 1);
    }

    Glyph find(uint32_t c, int style, bool wide) {
        const uint64_t key = static_cast<uint64_t>(c) << 3 | style << 1 | (wide ? 1 : 0);
        if (const auto known = glyphs.find(key); known != glyphs.end()) return known->second;
        const SkFontStyle wanted(style & 1 ? 700 : 400, SkFontStyle::kNormal_Width, style & 2 ? SkFontStyle::kItalic_Slant : SkFontStyle::kUpright_Slant);
        const bool emoji = wide && u_hasBinaryProperty(static_cast<UChar32>(c), UCHAR_EMOJI_PRESENTATION);
        Glyph glyph{styles[style], fonts[styles[style]].unicharToGlyph(static_cast<SkUnichar>(c)), 0};
        if (glyph.id == 0 || emoji) {
            const auto manager = font_manager();
            sk_sp<SkTypeface> face;
            const auto attempt = [&](const char *name) {
                if (face) return;
                auto found = manager->matchFamilyStyle(name, wanted);
                if (found && found->unicharToGlyph(static_cast<SkUnichar>(c)) != 0) face = std::move(found);
            };
            if (emoji) attempt("Noto Color Emoji");
            // Symbols that are one cell wide are text, not coloured pictures.
            else for (const char *name : {"DejaVu Sans Mono", "Noto Sans Mono", "Noto Sans Symbols2", "Noto Sans Symbols"}) attempt(name);
            if (!face) face = manager->matchFamilyStyleCharacter(family.c_str(), wanted, nullptr, 0, static_cast<SkUnichar>(c));
            if (face) {
                glyph.id = face->unicharToGlyph(static_cast<SkUnichar>(c));
                glyph.font = add(face, size, wanted);
                // Others are wider than our cells, or narrower.
                const float room = static_cast<float>(width * (wide ? 2 : 1)) / scale;
                float taken = fonts[glyph.font].getWidth(glyph.id);
                if (taken > room * 1.02f) {
                    glyph.font = add(face, std::max(1.f, std::floor(size * room / taken * 4) / 4), wanted);
                    taken = fonts[glyph.font].getWidth(glyph.id);
                }
                glyph.x = (room - taken) / 2;
            }
        }
        glyphs.emplace(key, glyph);
        return glyph;
    }
};

mg_grid_font *mg_grid_font_create(const char *family, float size, float scale) {
    const auto manager = font_manager();
    auto *f = new mg_grid_font{};
    f->family = family;
    f->size = size;
    f->scale = scale;
    for (int style = 0; style < 4; style++) {
        const SkFontStyle wanted(style & 1 ? 700 : 400, SkFontStyle::kNormal_Width, style & 2 ? SkFontStyle::kItalic_Slant : SkFontStyle::kUpright_Slant);
        auto face = manager->matchFamilyStyle(family, wanted);
        if (!face) face = manager->matchFamilyStyle("monospace", wanted);
        if (!face) face = manager->legacyMakeTypeface(nullptr, wanted);
        if (!face) { delete f; return nullptr; }
        f->styles[style] = f->add(face, size, wanted);
    }
    SkFontMetrics m;
    const SkFont &plain = f->fonts[f->styles[0]];
    plain.getMetrics(&m);
    const auto pixels = [&](float points) { return static_cast<int>(std::lround(points * scale)); };
    f->width = std::max(1, pixels(plain.getWidth(plain.unicharToGlyph('0'))));
    f->baseline = static_cast<int>(std::ceil(-m.fAscent * scale - 0.1f));
    f->height = std::max(1, f->baseline + static_cast<int>(std::ceil((m.fDescent + m.fLeading) * scale - 0.1f)));
    f->light = std::max(1, pixels(size / 13));
    f->heavy = std::max(f->light + 1, f->light * 2);
    SkScalar under = 0;
    // Some fonts put it right against the letters.
    if (!m.hasUnderlinePosition(&under) || under < size * 0.1f) under = size * 0.1f;
    const float line = static_cast<float>(f->light) / scale;
    f->metrics = {static_cast<float>(f->width) / scale, static_cast<float>(f->height) / scale, static_cast<float>(f->baseline) / scale,
                  std::min(std::round((static_cast<float>(f->baseline) / scale + under) * scale), static_cast<float>(f->height - f->light)) / scale, line};
    return f;
}

char *mg_fixed_font_families(void) {
    std::set<std::string> names;
    FcPattern *wanted = FcPatternBuild(nullptr, FC_SPACING, FcTypeInteger, FC_MONO, FC_SCALABLE, FcTypeBool, FcTrue, FC_LANG, FcTypeString, "en", nullptr);
    FcObjectSet *what = FcObjectSetBuild(FC_FAMILY, nullptr);
    if (FcFontSet *found = FcFontList(nullptr, wanted, what)) {
        for (int i = 0; i < found->nfont; i++) {
            FcChar8 *name = nullptr;
            if (FcPatternGetString(found->fonts[i], FC_FAMILY, 0, &name) == FcResultMatch) names.insert(reinterpret_cast<const char *>(name));
        }
        FcFontSetDestroy(found);
    }
    FcObjectSetDestroy(what);
    FcPatternDestroy(wanted);
    std::string text;
    for (const auto &name : names) text += name + "\n";
    return strdup(text.c_str());
}
void mg_free_string(char *text) { free(text); }

void mg_grid_font_destroy(mg_grid_font *f) { delete f; }
mg_grid_metrics mg_grid_font_get_metrics(const mg_grid_font *f) { return f->metrics; }

namespace {

// Draws in pixels from the corner of a cell.
struct Box {
    SkCanvas *canvas;
    const mg_grid_font &f;
    SkPaint paint;
    const int w = f.width, h = f.height;
    const int cx = (w - f.light) / 2, cy = (h - f.light) / 2; // Where a light line begins.

    Box(SkCanvas *canvas, const mg_grid_font &font, SkColor4f color) : canvas(canvas), f(font), paint(color) {}

    void fill(int x0, int y0, int x1, int y1) {
        if (x1 > x0 && y1 > y0) canvas->drawIRect(SkIRect::MakeLTRB(x0, y0, x1, y1), paint);
    }
    void stroke(const SkPath &path) {
        paint.setAntiAlias(true);
        paint.setStyle(SkPaint::kStroke_Style);
        paint.setStrokeWidth(static_cast<float>(f.light));
        canvas->save();
        canvas->clipIRect(SkIRect::MakeWH(w, h));
        canvas->drawPath(path, paint);
        canvas->restore();
    }

    void lines(const char *arm) {
        const int weight[4] = {arm[0] - '0', arm[1] - '0', arm[2] - '0', arm[3] - '0'};
        const int gap = f.light + std::max(1, f.light / 2); // From the middle to each half of a double line.
        for (int side = 0; side < 4; side++) {
            if (weight[side] == 0) continue;
            const bool vertical = side % 2 == 0, forward = side == 1 || side == 2;
            const int middle = vertical ? cx : cy, along = vertical ? cy : cx, length = vertical ? h : w;
            // The arms to either side of it: first the one towards zero.
            const int before = weight[vertical ? 3 : 0], after = weight[vertical ? 1 : 2], opposite = weight[(side + 2) % 4];
            // `start` is how far beyond the middle it begins; negative is across.
            const auto draw = [&](int at, int thick, int start, int cover) {
                int from, to;
                if (forward) { from = along + start - cover; to = length; }
                else { from = 0; to = along + f.light - start + cover; }
                if (vertical) fill(at, from, at + thick, to);
                else fill(from, at, to, at + thick);
            };
            if (weight[side] == 3) {
                for (int half = -1; half <= 1; half += 2) {
                    const int near = half < 0 ? before : after, far = half < 0 ? after : before;
                    draw(middle + half * gap, f.light, near == 3 ? gap : near == 0 && far == 3 ? -gap : 0, 0);
                }
                continue;
            }
            const int thick = weight[side] == 2 ? f.heavy : f.light;
            int start = 0, cover = 0;
            if (before == 3 && after == 3) start = opposite ? 0 : gap;
            else if (before == 3 || after == 3) start = opposite ? 0 : -gap;
            else if (before == 2 || after == 2) cover = (f.heavy - f.light + 1) / 2;
            draw(middle - (thick - f.light) / 2, thick, start, cover);
        }
    }

    void dashes(int count, bool vertical, bool heavy) {
        const int length = vertical ? h : w, thick = heavy ? f.heavy : f.light;
        const int at = (vertical ? cx : cy) - (thick - f.light) / 2;
        for (int i = 0; i < count; i++) {
            const int from = length * i / count, to = length * (i + 1) / count, gap = std::max(1, (to - from) / 3);
            const int a = from + gap / 2, b = to - (gap - gap / 2);
            if (vertical) fill(at, a, at + thick, b);
            else fill(a, at, b, at + thick);
        }
    }

    void arc(bool down, bool right) {
        const float half = static_cast<float>(f.light) / 2, x = static_cast<float>(cx) + half, y = static_cast<float>(cy) + half;
        const float end_x = right ? static_cast<float>(w) : 0, end_y = down ? static_cast<float>(h) : 0;
        const float r = std::min(std::abs(end_x - x), std::abs(end_y - y));
        SkPathBuilder path;
        path.moveTo(x, end_y);
        path.lineTo(x, y + (down ? r : -r));
        path.arcTo({x, y}, {x + (right ? r : -r), y}, r);
        path.lineTo(end_x, y);
        stroke(path.detach());
    }

    void draw(uint32_t c) {
        const float fw = static_cast<float>(w), fh = static_cast<float>(h);
        if (c >= 0x2800 && c <= 0x28FF) {
            // Dots 1 2 3 and 7 on the left, 4 5 6 and 8 on the right.
            constexpr int at[8][2] = {{0, 0}, {0, 1}, {0, 2}, {1, 0}, {1, 1}, {1, 2}, {0, 3}, {1, 3}};
            const float radius = std::max(0.5f, std::min(fw / 2, fh / 4) * 0.3f);
            paint.setAntiAlias(true);
            for (int i = 0; i < 8; i++) {
                if ((c - 0x2800) >> i & 1) canvas->drawCircle(fw * (0.25f + 0.5f * static_cast<float>(at[i][0])), fh * (0.125f + 0.25f * static_cast<float>(at[i][1])), radius, paint);
            }
            return;
        }
        if (c >= 0xE0B0) {
            const bool right = c <= 0xE0B1, solid = c % 2 == 0;
            SkPathBuilder path;
            path.moveTo(right ? 0 : fw, 0);
            path.lineTo(right ? fw : 0, fh / 2);
            path.lineTo(right ? 0 : fw, fh);
            if (!solid) return stroke(path.detach());
            path.close();
            paint.setAntiAlias(true);
            canvas->drawPath(path.detach(), paint);
            return;
        }
        if (c >= 0x2580) {
            const auto part = [](int whole, int n) { return static_cast<int>(std::lround(whole * n / 8.0)); };
            if (c == 0x2580) fill(0, 0, w, part(h, 4));
            else if (c <= 0x2588) fill(0, h - part(h, static_cast<int>(c - 0x2580)), w, h);
            else if (c <= 0x258F) fill(0, 0, std::max(1, part(w, static_cast<int>(0x2590 - c))), h);
            else if (c == 0x2590) fill(part(w, 4), 0, w, h);
            else if (c <= 0x2593) {
                paint.setAlphaf(paint.getAlphaf() * 0.25f * static_cast<float>(c - 0x2590));
                fill(0, 0, w, h);
            }
            else if (c == 0x2594) fill(0, 0, w, std::max(1, part(h, 1)));
            else if (c == 0x2595) fill(w - std::max(1, part(w, 1)), 0, w, h);
            else {
                const int which = quarters[c - 0x2596], x = part(w, 4), y = part(h, 4);
                if (which & 1) fill(0, 0, x, y);
                if (which & 2) fill(x, 0, w, y);
                if (which & 4) fill(0, y, x, h);
                if (which & 8) fill(x, y, w, h);
            }
            return;
        }
        switch (c) {
        case 0x2504: case 0x2505: case 0x2506: case 0x2507: return dashes(3, c >= 0x2506, c % 2);
        case 0x2508: case 0x2509: case 0x250A: case 0x250B: return dashes(4, c >= 0x250A, c % 2);
        case 0x254C: case 0x254D: case 0x254E: case 0x254F: return dashes(2, c >= 0x254E, c % 2);
        case 0x256D: return arc(true, true);
        case 0x256E: return arc(true, false);
        case 0x256F: return arc(false, false);
        case 0x2570: return arc(false, true);
        case 0x2571: case 0x2572: case 0x2573: {
            SkPathBuilder path;
            // A little longer, so that the ends are not cut off slanted.
            const float dx = fw / 8, dy = fh / 8;
            if (c != 0x2572) { path.moveTo(-dx, fh + dy); path.lineTo(fw + dx, -dy); }
            if (c != 0x2571) { path.moveTo(-dx, -dy); path.lineTo(fw + dx, fh + dy); }
            return stroke(path.detach());
        }
        default: return lines(arms + (c - 0x2500) * 4);
        }
    }
};

// A letter with marks, or an emoji of several parts, as text of its own.
void draw_cluster(mg_canvas *c, const mg_grid_font *f, const std::u16string &text, const mg_grid_glyph &g, float x, float y) {
    const mg_text_style style{f->family.c_str(), f->size, g.bold ? 700 : 400, g.color, MG_ALIGN_LEFT, 1, 0, nullptr};
    mg_text *t = mg_text_create(reinterpret_cast<const uint16_t *>(text.data()), text.size(), &style, 0, 0, 10000);
    const mg_text_metrics m = mg_text_get_metrics(t);
    const float room = f->metrics.width * (g.wide ? 2 : 1), fit = m.width > room * 1.02f ? room / m.width : 1;
    c->sk()->save();
    c->sk()->translate(x + (room - m.width * fit) / 2, y + f->metrics.baseline - m.baseline * fit);
    c->sk()->scale(fit, fit);
    mg_text_draw(t, c, 0, 0);
    c->sk()->restore();
    mg_text_destroy(t);
}

} // namespace

void mg_canvas_draw_grid(mg_canvas *c, mg_grid_font *f, const mg_grid_glyph *glyphs, size_t count, float x, float y) {
    SkCanvas *canvas = c->sk();
    std::vector<SkGlyphID> ids;
    std::vector<SkPoint> positions;
    size_t first = 0;
    int font = -1;
    // Neighbours that look the same are drawn together.
    const auto flush = [&] {
        if (!ids.empty()) {
            SkPaint paint(to_sk(glyphs[first].color));
            paint.setAntiAlias(true);
            canvas->drawGlyphs(ids, positions, {x, y + f->metrics.baseline}, f->fonts[static_cast<size_t>(font)], paint);
        }
        ids.clear();
        positions.clear();
    };
    for (size_t i = 0; i < count; i++) {
        const mg_grid_glyph &g = glyphs[i];
        const float left = static_cast<float>(g.column) * f->metrics.width;
        uint32_t character = g.character;
        if (g.extra_count > 0) {
            std::u16string text, joined(static_cast<size_t>(g.extra_count + 1) * 4, 0);
            const auto append = [&](uint32_t c) {
                if (c > 0x10FFFF) return;
                if (c >= 0x10000) { text += static_cast<char16_t>(0xD7C0 + (c >> 10)); text += static_cast<char16_t>(0xDC00 | (c & 0x3FF)); }
                else text += static_cast<char16_t>(c);
            };
            append(character);
            for (int32_t n = 0; n < g.extra_count; n++) append(g.extra[n]);
            UErrorCode error = U_ZERO_ERROR;
            const int32_t length = unorm2_normalize(unorm2_getNFCInstance(&error), text.data(), static_cast<int32_t>(text.size()), joined.data(), static_cast<int32_t>(joined.size()), &error);
            if (U_SUCCESS(error)) { joined.resize(static_cast<size_t>(length)); text = joined; }
            if (text.size() != 1) {
                flush();
                draw_cluster(c, f, text, g, x + left, y);
                continue;
            }
            character = text[0];
        }
        if (is_drawn(character)) {
            flush();
            canvas->save();
            canvas->translate(x + left, y);
            canvas->scale(1 / f->scale, 1 / f->scale);
            Box(canvas, *f, to_sk(g.color)).draw(character);
            canvas->restore();
            continue;
        }
        const Glyph glyph = f->find(character, (g.bold ? 1 : 0) | (g.italic ? 2 : 0), g.wide);
        const mg_color &a = g.color, &b = glyphs[first].color;
        if (ids.empty() || glyph.font != font || a.r != b.r || a.g != b.g || a.b != b.b || a.a != b.a) {
            flush();
            first = i;
            font = glyph.font;
        }
        ids.push_back(glyph.id);
        positions.push_back({left + glyph.x, 0});
    }
    flush();
}
