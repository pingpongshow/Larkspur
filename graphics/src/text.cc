#include "canvas.h"

#include <fontconfig/fontconfig.h>
#include <unicode/ubrk.h>
#include <unicode/uchar.h>
#include <unicode/ubidi.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <memory>

#include "include/core/SkCanvas.h"
#include "include/core/SkFont.h"
#include "include/core/SkFontArguments.h"
#include "include/core/SkFontMetrics.h"
#include "include/core/SkFontMgr.h"
#include "include/core/SkStream.h"
#include "include/core/SkTypeface.h"
#include "include/ports/SkFontMgr_fontconfig.h"
#include "include/ports/SkFontScanner_FreeType.h"
#include "modules/skparagraph/include/FontCollection.h"
#include "modules/skparagraph/include/Paragraph.h"
#include "modules/skparagraph/include/ParagraphBuilder.h"
#include "modules/skparagraph/include/ParagraphStyle.h"
#include "modules/skparagraph/include/TextStyle.h"
#include "modules/skparagraph/include/TypefaceFontProvider.h"
#include "modules/skunicode/include/SkUnicode_icu.h"

namespace tl = skia::textlayout;

struct mg_text {
    std::unique_ptr<tl::Paragraph> paragraph;
    size_t length; // UTF-16
    bool rtl;      // Paragraph direction
    bool ends_with_newline;
    bool no_wrap;
};

sk_sp<SkFontMgr> font_manager() {
    static sk_sp<SkFontMgr> manager = SkFontMgr_New_FontConfig(FcConfigReference(nullptr), SkFontScanner_Make_FreeType());
    return manager;
}

static sk_sp<tl::FontCollection> fonts() {
    static sk_sp<tl::FontCollection> collection = [] {
        auto c = sk_make_sp<tl::FontCollection>();
        c->setDefaultFontManager(font_manager());
        c->enableFontFallback();
        return c;
    }();
    return collection;
}

static sk_sp<SkUnicode> unicode() {
    static sk_sp<SkUnicode> instance = SkUnicodes::ICU::Make();
    return instance;
}

static SkPaint text_paint(mg_color color) {
    SkPaint paint(to_sk(color));
    paint.setAntiAlias(true);
    return paint;
}

struct mg_font {
    sk_sp<SkTypeface> face;
    sk_sp<tl::FontCollection> collection;
};
static const char *const only_family = "this one";

mg_font *mg_font_open(const char *path, int32_t index) {
    auto face = font_manager()->makeFromFile(path, index);
    if (!face || face->countGlyphs() == 0) return nullptr;
    auto provider = sk_make_sp<tl::TypefaceFontProvider>();
    provider->registerTypeface(face, SkString(only_family));
    auto collection = sk_make_sp<tl::FontCollection>();
    collection->setAssetFontManager(std::move(provider));
    collection->disableFontFallback();
    return new mg_font{std::move(face), std::move(collection)};
}
void mg_font_destroy(mg_font *f) { delete f; }
bool mg_font_has(const mg_font *f, uint32_t character) { return f->face->unicharToGlyph(static_cast<SkUnichar>(character)) != 0; }
int32_t mg_font_glyph_count(const mg_font *f) { return f->face->countGlyphs(); }

size_t mg_font_characters(const mg_font *f, uint32_t *out, size_t capacity) {
    size_t count = 0;
    constexpr int block = 1024;
    SkUnichar characters[block];
    SkGlyphID glyphs[block];
    // Whole blocks at a time; there are just over a million code points.
    for (SkUnichar start = 0; start < 0x110000; start += block) {
        for (int i = 0; i < block; i++) characters[i] = start + i;
        f->face->unicharsToGlyphs({characters, block}, {glyphs, block});
        for (int i = 0; i < block; i++) {
            if (glyphs[i] == 0) continue;
            if (count < capacity) out[count] = static_cast<uint32_t>(characters[i]);
            count++;
        }
    }
    return count;
}

size_t mg_font_table(const mg_font *f, uint32_t tag, uint8_t *out, size_t capacity) {
    const size_t size = f->face->getTableSize(tag);
    if (size > 0 && capacity > 0) f->face->getTableData(tag, 0, std::min(size, capacity), out);
    return size;
}

void mg_canvas_draw_character(mg_canvas *c, const mg_font *f, uint32_t character, float size, mg_rect r, mg_color color) {
    SkFont font(f->face, size);
    font.setHinting(SkFontHinting::kNone);
    font.setSubpixel(true);
    font.setEdging(SkFont::Edging::kAntiAlias);
    const SkGlyphID glyph = f->face->unicharToGlyph(static_cast<SkUnichar>(character));
    SkFontMetrics metrics;
    font.getMetrics(&metrics);
    // Some fonts claim far more height than they use.
    const float tall = metrics.fDescent - metrics.fAscent;
    if (tall > size * 1.6f) font.setSize(size * 1.6f * size / tall), font.getMetrics(&metrics);
    const float width = font.getWidth(glyph);
    const SkPoint at = {r.x + (r.width - width) / 2, r.y + (r.height - metrics.fAscent - metrics.fDescent) / 2};
    c->sk()->drawGlyphs({&glyph, 1}, {&at, 1}, {0, 0}, font, text_paint(color));
}

// The window server has its own description of these in server/src/graphics.rs, as Rust can't read ours.
static_assert(sizeof(mg_text_style) == 56 && sizeof(mg_text_metrics) == 20, "change server/src/graphics.rs too");

mg_text *mg_text_create(const uint16_t *utf16, size_t length, const mg_text_style *style,
                        size_t underline_start, size_t underline_end, float max_width) {
    const auto *chars = reinterpret_cast<const char16_t *>(utf16);
    const bool rtl = length > 0 && ubidi_getBaseDirection(chars, static_cast<int32_t>(length)) == UBIDI_RTL;

    tl::TextStyle text;
    text.setFontFamilies({SkString(style->font ? only_family : style->family)});
    text.setFontSize(style->size);
    // One from a file is as it is, and not made bolder.
    text.setFontStyle(style->font ? style->font->face->fontStyle() : SkFontStyle(style->weight, SkFontStyle::kNormal_Width, SkFontStyle::kUpright_Slant));
    text.setForegroundPaint(text_paint(style->color));
    // Glyph shapes and spacing stay true at every size and scale.
    text.setFontHinting(SkFontHinting::kNone);
    text.setSubpixel(true);

    tl::ParagraphStyle paragraph;
    paragraph.setTextStyle(text);
    paragraph.turnHintingOff();
    paragraph.setApplyRoundingHack(false);
    paragraph.setTextDirection(rtl ? tl::TextDirection::kRtl : tl::TextDirection::kLtr);
    paragraph.setTextAlign(style->align == MG_ALIGN_CENTER     ? tl::TextAlign::kCenter
                           : style->align == MG_ALIGN_TRAILING ? tl::TextAlign::kEnd
                           : style->align == MG_ALIGN_LEFT     ? tl::TextAlign::kLeft
                           : style->align == MG_ALIGN_RIGHT    ? tl::TextAlign::kRight
                                                               : tl::TextAlign::kStart);
    if (style->max_lines > 0) {
        paragraph.setMaxLines(style->max_lines);
        paragraph.setEllipsis(std::u16string(u"…"));
    }

    const auto from = style->font ? style->font->collection : fonts();
    auto builder = tl::ParagraphBuilder::make(paragraph, from, unicode());
    underline_end = std::min(underline_end, length);
    underline_start = std::min(underline_start, underline_end);

    // A tab is a gap that ends at the next stop, counted from the start of the
    // text. A gap takes up one character, so offsets stay the same.
    float column = 0;
    const auto width_of = [&](size_t start, size_t end) {
        auto measure = tl::ParagraphBuilder::make(paragraph, from, unicode());
        measure->pushStyle(text);
        measure->addText(std::u16string(chars + start, end - start));
        auto built = measure->Build();
        built->layout(std::numeric_limits<float>::max());
        return built->getMaxIntrinsicWidth();
    };
    size_t after_tab = 0;
    const auto add = [&](size_t start, size_t end, const tl::TextStyle &look) {
        builder->pushStyle(look);
        for (size_t i = start; style->tab_width > 0 && i < end; i++) {
            if (chars[i] != u'\t') continue;
            builder->addText(std::u16string(chars + start, i - start));
            column += width_of(after_tab, i);
            float gap = style->tab_width - std::fmod(column, style->tab_width);
            if (gap < style->size / 4) gap += style->tab_width;
            column += gap;
            builder->addPlaceholder(tl::PlaceholderStyle(gap, 1, tl::PlaceholderAlignment::kBaseline, tl::TextBaseline::kAlphabetic, 0));
            start = after_tab = i + 1;
        }
        builder->addText(std::u16string(chars + start, end - start));
        builder->pop();
    };
    add(0, underline_start, text);
    if (underline_end > underline_start) {
        tl::TextStyle marked = text;
        marked.setDecoration(tl::TextDecoration::kUnderline);
        marked.setDecorationMode(tl::TextDecorationMode::kGaps);
        marked.setDecorationColor(to_sk(style->color).toSkColor());
        add(underline_start, underline_end, marked);
    }
    add(underline_end, length, text);
    auto built = builder->Build();
    built->layout(max_width);
    return new mg_text{std::move(built), length, rtl, length > 0 && chars[length - 1] == u'\n', false};
}

mg_text *mg_text_create_runs(const uint16_t *utf16, size_t length, const mg_text_run *runs, size_t count,
                             const mg_paragraph_style *style, float max_width) {
    const auto *chars = reinterpret_cast<const char16_t *>(utf16);
    const auto look_of = [&](const mg_text_run &r) {
        tl::TextStyle t;
        std::vector<SkString> families;
        for (const char *at = r.families; at && *at;) {
            const char *end = std::strchr(at, ',');
            const size_t n = end ? static_cast<size_t>(end - at) : std::strlen(at);
            if (n > 0) families.emplace_back(at, n);
            at += n + (end ? 1 : 0);
        }
        if (families.empty()) families.emplace_back("Inter");
        t.setFontFamilies(std::move(families));
        t.setFontSize(r.size);
        t.setFontStyle(SkFontStyle(r.weight, SkFontStyle::kNormal_Width, r.italic ? SkFontStyle::kItalic_Slant : SkFontStyle::kUpright_Slant));
        t.setForegroundPaint(text_paint(r.color));
        if (r.background.a > 0) t.setBackgroundPaint(text_paint(r.background));
        if (r.underline || r.strike) {
            t.setDecoration(static_cast<tl::TextDecoration>((r.underline ? tl::TextDecoration::kUnderline : 0) | (r.strike ? tl::TextDecoration::kLineThrough : 0)));
            t.setDecorationMode(tl::TextDecorationMode::kGaps);
            t.setDecorationColor(to_sk(r.color).toSkColor());
        }
        if (r.raise != 0) t.setBaselineShift(-r.raise);
        if (r.spacing != 0) t.setLetterSpacing(r.spacing);
        if (r.line_height > 0) t.setHeight(r.line_height), t.setHeightOverride(true), t.setHalfLeading(true);
        t.setFontHinting(SkFontHinting::kNone);
        t.setSubpixel(true);
        return t;
    };
    tl::ParagraphStyle paragraph;
    if (count > 0) paragraph.setTextStyle(look_of(runs[0]));
    paragraph.turnHintingOff();
    paragraph.setApplyRoundingHack(false);
    paragraph.setTextDirection(style->rtl ? tl::TextDirection::kRtl : tl::TextDirection::kLtr);
    paragraph.setTextAlign(style->justified                     ? tl::TextAlign::kJustify
                           : style->align == MG_ALIGN_CENTER   ? tl::TextAlign::kCenter
                           : style->align == MG_ALIGN_TRAILING ? tl::TextAlign::kEnd
                           : style->align == MG_ALIGN_LEFT     ? tl::TextAlign::kLeft
                           : style->align == MG_ALIGN_RIGHT    ? tl::TextAlign::kRight
                                                               : tl::TextAlign::kStart);
    auto builder = tl::ParagraphBuilder::make(paragraph, fonts(), unicode());
    for (size_t i = 0; i < count; i++) {
        const auto &r = runs[i];
        const size_t start = std::min(r.start, length), end = std::min(std::max(r.end, start), length);
        builder->pushStyle(look_of(r));
        if (r.is_box) {
            // Its baseline is where the letters stand.
            builder->addPlaceholder(tl::PlaceholderStyle(std::max(r.box_width, 0.f), std::max(r.box_height, 0.f), tl::PlaceholderAlignment::kBaseline,
                                                         tl::TextBaseline::kAlphabetic, r.box_height - r.box_below));
        } else {
            builder->addText(std::u16string(chars + start, end - start));
        }
        builder->pop();
    }
    auto built = builder->Build();
    auto *made = new mg_text{std::move(built), length, style->rtl, length > 0 && chars[length - 1] == u'\n', style->no_wrap};
    mg_text_set_width(made, max_width);
    return made;
}
void mg_text_set_width(mg_text *t, float max_width) {
    if (t->no_wrap) {
        // As wide as it needs to be, and not wider, so that it can still be in the middle.
        t->paragraph->layout(1e6f);
        max_width = std::max(max_width, std::ceil(t->paragraph->getMaxIntrinsicWidth()) + 1);
    }
    t->paragraph->layout(max_width);
}
void mg_text_widths(const mg_text *t, float *longest, float *narrowest) {
    *longest = t->length == 0 ? 0 : t->paragraph->getMaxIntrinsicWidth();
    *narrowest = t->length == 0 ? 0 : t->paragraph->getMinIntrinsicWidth();
}
size_t mg_text_lines(const mg_text *t, mg_text_line *out, size_t capacity) {
    std::vector<tl::LineMetrics> lines;
    t->paragraph->getLineMetrics(lines);
    for (size_t i = 0; i < std::min(capacity, lines.size()); i++) {
        const auto &l = lines[i];
        out[i] = {l.fStartIndex, std::min(l.fEndIncludingNewline, t->length), static_cast<float>(l.fBaseline - l.fAscent), static_cast<float>(l.fHeight),
                  static_cast<float>(l.fBaseline), static_cast<float>(l.fLeft), static_cast<float>(l.fWidth)};
    }
    return lines.size();
}

void mg_text_destroy(mg_text *t) { delete t; }

mg_text_metrics mg_text_get_metrics(const mg_text *t) {
    auto &p = *t->paragraph;
    // Nothing written takes no room. The library answers with the whole width
    // when that is aligned to the right.
    const float width = t->length == 0 ? 0 : p.getLongestLine();
    return {width, p.getHeight(), p.getAlphabeticBaseline(), static_cast<int32_t>(p.lineNumber()), p.didExceedMaxLines()};
}

void mg_text_draw(mg_text *t, mg_canvas *c, float x, float y) { t->paragraph->paint(c->sk(), x, y); }

void mg_text_set_color(mg_text *t, mg_color color) {
    t->paragraph->updateForegroundPaint(0, t->length, text_paint(color));
}

mg_rect mg_text_caret(mg_text *t, size_t offset) {
    auto &p = *t->paragraph;
    offset = std::min(offset, t->length);
    tl::Paragraph::GlyphInfo glyph;
    const auto edge = [](const tl::Paragraph::GlyphInfo &g, bool leading) -> mg_rect {
        const SkRect &r = g.fGraphemeLayoutBounds;
        const bool left = (g.fDirection == tl::TextDirection::kLtr) == leading;
        return {left ? r.left() : r.right(), r.top(), 0, r.height()};
    };
    // After the previous character is where typing continues, so prefer it
    // unless it ends a line.
    const bool on_empty_last_line = offset == t->length && t->ends_with_newline;
    if (offset > 0 && !on_empty_last_line && p.getGlyphInfoAtUTF16Offset(offset - 1, &glyph) &&
        (offset == t->length || p.getLineNumberAtUTF16Offset(offset) == p.getLineNumberAtUTF16Offset(offset - 1))) {
        return edge(glyph, false);
    }
    if (offset < t->length && p.getGlyphInfoAtUTF16Offset(offset, &glyph)) return edge(glyph, true);
    // Empty text, or the empty last line after a newline.
    std::vector<tl::LineMetrics> lines;
    p.getLineMetrics(lines);
    if (lines.empty()) return {0, 0, 0, p.getHeight()};
    const auto &line = lines.back();
    return {static_cast<float>(line.fLeft + (t->rtl ? line.fWidth : 0)), static_cast<float>(line.fBaseline - line.fAscent), 0,
            static_cast<float>(line.fAscent + line.fDescent)};
}

size_t mg_text_offset_at(mg_text *t, float x, float y) {
    if (t->length == 0) return 0;
    const auto hit = t->paragraph->getGlyphPositionAtCoordinate(x, y);
    return std::min(static_cast<size_t>(std::max(hit.position, 0)), t->length);
}

bool mg_text_is_rtl_at(mg_text *t, size_t offset) {
    tl::Paragraph::GlyphInfo glyph;
    if (t->length == 0) return false;
    if (!t->paragraph->getGlyphInfoAtUTF16Offset(std::min(offset, t->length - 1), &glyph)) return t->rtl;
    return glyph.fDirection == tl::TextDirection::kRtl;
}

size_t mg_text_range_rects(mg_text *t, size_t start, size_t end, mg_rect *out, size_t capacity) {
    const auto boxes = t->paragraph->getRectsForRange(start, std::min(end, t->length), tl::RectHeightStyle::kMax, tl::RectWidthStyle::kTight);
    for (size_t i = 0; i < std::min(capacity, boxes.size()); i++) {
        const SkRect &r = boxes[i].rect;
        out[i] = {r.left(), r.top(), r.width(), r.height()};
    }
    return boxes.size();
}

namespace {
struct WordBreaks {
    UBreakIterator *it;
    WordBreaks(const uint16_t *text, size_t length) {
        UErrorCode error = U_ZERO_ERROR;
        it = ubrk_open(UBRK_WORD, nullptr, reinterpret_cast<const UChar *>(text), static_cast<int32_t>(length), &error);
        if (U_FAILURE(error)) it = nullptr;
    }
    ~WordBreaks() { if (it) ubrk_close(it); }
};
} // namespace

void mg_word_at(const uint16_t *text, size_t length, size_t offset, size_t *start, size_t *end) {
    *start = 0;
    *end = length;
    WordBreaks words(text, length);
    if (!words.it || length == 0) return;
    const int32_t at = static_cast<int32_t>(std::min(offset, length - 1));
    const int32_t next = ubrk_following(words.it, at);
    *end = next == UBRK_DONE ? length : static_cast<size_t>(next);
    const int32_t previous = ubrk_previous(words.it);
    *start = previous == UBRK_DONE ? 0 : static_cast<size_t>(previous);
}

size_t mg_word_move(const uint16_t *text, size_t length, size_t offset, bool forward) {
    WordBreaks words(text, length);
    if (!words.it) return forward ? length : 0;
    // The status after a boundary says what kind of run ends there.
    const auto is_word = [&] { return ubrk_getRuleStatus(words.it) >= UBRK_WORD_NONE_LIMIT; };
    if (forward) {
        for (int32_t p = ubrk_following(words.it, static_cast<int32_t>(offset)); p != UBRK_DONE; p = ubrk_next(words.it)) {
            if (is_word()) return static_cast<size_t>(p);
        }
        return length;
    }
    size_t best = 0;
    int32_t from = ubrk_first(words.it);
    for (int32_t p = ubrk_next(words.it); p != UBRK_DONE && static_cast<size_t>(from) < offset; from = p, p = ubrk_next(words.it)) {
        if (is_word()) best = static_cast<size_t>(from);
    }
    return best;
}
