// Exercises drawing, text layout, hit testing and word rules without a screen.
#include <algorithm>
#include <fontconfig/fontconfig.h>
#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

#include "larkspur_graphics.h"

static int failures = 0;
#define CHECK(x) do { if (!(x)) { failures++; std::printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #x); } } while (0)

static const uint16_t *u16(const std::u16string &s) { return reinterpret_cast<const uint16_t *>(s.data()); }
static mg_text *make(const std::u16string &s, float width = 1000, int lines = 0, mg_align align = MG_ALIGN_LEADING) {
    mg_text_style style{"Inter", 16, 400, {0, 0, 0, 1}, align, lines, 0};
    return mg_text_create(u16(s), s.size(), &style, 0, 0, width);
}

int main() {
    {   // A typeface from its file, also one style of a variable one.
        FcPattern *pattern = FcNameParse(reinterpret_cast<const FcChar8 *>("JetBrains Mono:bold"));
        FcConfigSubstitute(nullptr, pattern, FcMatchPattern); FcDefaultSubstitute(pattern);
        FcResult result; FcPattern *found = FcFontMatch(nullptr, pattern, &result); FcChar8 *path = nullptr;
        FcPatternGetString(found, FC_FILE, 0, &path);
        mg_font *f = mg_font_open(reinterpret_cast<const char *>(path), 0);
        CHECK(f && mg_font_glyph_count(f) > 500 && !mg_font_open("/etc/passwd", 0) && !mg_font_open("/none", 0));
        std::vector<uint32_t> has(mg_font_characters(f, nullptr, 0));
        CHECK(has.size() > 500 && mg_font_characters(f, has.data(), has.size()) == has.size() && std::count(has.begin(), has.end(), U'A') == 1 && std::is_sorted(has.begin(), has.end()));
        CHECK(mg_font_has(f, U'A') && !mg_font_has(f, 0x10FFFD));
        uint8_t name[6] = {};
        CHECK(mg_font_table(f, 'n' << 24 | 'a' << 16 | 'm' << 8 | 'e', name, 6) > 200 && name[3] > 3 && mg_font_table(f, 1, name, 6) == 0);
        mg_text_style style = {"Inter", 20, 400, {0, 0, 0, 1}, MG_ALIGN_LEADING, 1, 0, f};
        const std::u16string thin = u"iiii", wide = u"MMMM";
        mg_text *a = mg_text_create(reinterpret_cast<const uint16_t *>(thin.data()), 4, &style, 0, 0, 1000), *b = mg_text_create(reinterpret_cast<const uint16_t *>(wide.data()), 4, &style, 0, 0, 1000);
        CHECK(mg_text_get_metrics(a).width > 40 && std::abs(mg_text_get_metrics(a).width - mg_text_get_metrics(b).width) < 0.1f);
        mg_text_destroy(a); mg_text_destroy(b);
        std::vector<uint32_t> px(40 * 40, 0);
        mg_canvas *c = mg_canvas_create_raster(px.data(), 40, 40, 160);
        mg_canvas_draw_character(c, f, 'H', 24, {0, 0, 40, 40}, {0, 0, 0, 1});
        mg_canvas_destroy(c);
        int left = 40, right = 0;
        for (int y = 0; y < 40; y++) for (int x = 0; x < 40; x++) if (px[static_cast<size_t>(y * 40 + x)] >> 24 > 128) left = std::min(left, x), right = std::max(right, x);
        CHECK(left > 8 && right < 32 && std::abs(left - (39 - right)) <= 1);
        mg_font_destroy(f); FcPatternDestroy(found); FcPatternDestroy(pattern);
    }
    { // Pixels: fill, rounded corner, stroke stays inside, clip.
        const int n = 64;
        std::vector<uint32_t> px(n * n, 0);
        mg_canvas *c = mg_canvas_create_raster(px.data(), n, n, n * 4);
        mg_canvas_fill(c, {0, 0, 64, 64}, 16, {1, 0, 0, 1});
        mg_canvas_stroke(c, {20, 20, 20, 20}, 0, 1, {0, 0, 1, 1});
        mg_canvas_save(c);
        mg_canvas_scale(c, 2, 2); // Must not affect a pixel clip.
        mg_canvas_clip_pixels(c, {50, 30, 4, 4});
        mg_canvas_clear(c, {0, 1, 0, 1});
        mg_canvas_restore(c);
        mg_canvas_destroy(c);
        CHECK(px[0] == 0);                               // Corner cut away
        CHECK(px[32 * n + 5] == 0xFFFF0000);             // BGRA red
        CHECK(px[20 * n + 25] == 0xFF0000FF);            // Stroke on the edge
        CHECK(px[19 * n + 25] == 0xFFFF0000);            // and not outside it
        CHECK(px[31 * n + 51] == 0xFF00FF00);
        CHECK(px[31 * n + 55] == 0xFFFF0000);
    }
    { // Every caret maps back to its own offset, left to right.
        std::u16string s = u"Hello, wörld";
        mg_text *t = make(s);
        float last = -1;
        for (size_t i = 0; i <= s.size(); i++) {
            mg_rect r = mg_text_caret(t, i);
            CHECK(r.x > last && r.height > 10);
            CHECK(mg_text_offset_at(t, r.x, r.y + r.height / 2) == i);
            last = r.x;
        }
        CHECK(std::fabs(last - mg_text_get_metrics(t).width) < 0.5f);
        mg_text_destroy(t);
    }
    { // Arabic runs right to left from the right edge.
        std::u16string s = u"مرحبا";
        mg_text *t = make(s, 300);
        CHECK(mg_text_is_rtl_at(t, 0));
        CHECK(std::fabs(mg_text_caret(t, 0).x - 300) < 0.5f);
        CHECK(mg_text_caret(t, s.size()).x < mg_text_caret(t, 1).x);
        mg_text_destroy(t);
    }
    { // Tabs line up, and count as one character.
        mg_text_style style{"Inter", 16, 400, {0, 0, 0, 1}, MG_ALIGN_LEADING, 0, 40};
        const auto x = [&](const std::u16string &s, size_t i) {
            mg_text *t = mg_text_create(u16(s), s.size(), &style, 0, 0, 1000);
            float at = mg_text_caret(t, i).x;
            CHECK(mg_text_offset_at(t, at + 1, 5) == i);
            mg_text_destroy(t);
            return at;
        };
        CHECK(std::fabs(x(u"a\tb", 2) - 40) < 0.6f);
        CHECK(std::fabs(x(u"il\tb", 3) - 40) < 0.6f);
        CHECK(std::fabs(x(u"\t\tb", 2) - 80) < 0.6f);
        CHECK(std::fabs(x(u"a much longer word\tb", 19) / 40 - std::round(x(u"a much longer word\tb", 19) / 40)) < 0.02f);
    }
    { // Shapes and shadows.
        const int n = 40;
        std::vector<uint32_t> px(n * n, 0);
        mg_canvas *c = mg_canvas_create_raster(px.data(), n, n, n * 4);
        mg_path *p = mg_path_create("M0 0 H20 V20 Z");
        CHECK(p && !mg_path_create("nonsense"));
        mg_canvas_fill_path(c, p, {1, 0, 0, 1});
        mg_canvas_shadow(c, {25, 25, 10, 10}, 3, 6, {0, 0, 0, 1});
        mg_path_destroy(p);
        mg_canvas_destroy(c);
        CHECK(px[4 * n + 12] == 0xFFFF0000 && px[12 * n + 4] == 0);
        CHECK(px[30 * n + 30] >> 24 > 150 && px[30 * n + 22] >> 24 > 5 && px[30 * n + 22] >> 24 < 100);
    }
    { // Empty text still has a caret; newline starts a new line.
        mg_text *t = make(u"");
        CHECK(mg_text_caret(t, 0).height > 10);
        CHECK(mg_text_offset_at(t, 50, 5) == 0);
        mg_text_destroy(t);
        t = make(u"a\n");
        CHECK(mg_text_caret(t, 2).y > mg_text_caret(t, 1).y);
        mg_text_destroy(t);
    }
    { // Wrapping and truncation.
        mg_text *t = make(u"one two three four five six", 80);
        CHECK(mg_text_get_metrics(t).lines > 2);
        mg_text_destroy(t);
        t = make(u"one two three four five six", 80, 1);
        CHECK(mg_text_get_metrics(t).lines == 1 && mg_text_get_metrics(t).truncated);
        mg_text_destroy(t);
    }
    { // Selection boxes: one for a plain range, more across mixed directions.
        mg_rect r[8];
        mg_text *t = make(u"abc مرحبا def");
        CHECK(mg_text_range_rects(t, 0, 3, r, 8) == 1);
        CHECK(mg_text_range_rects(t, 2, 6, r, 8) >= 2);
        mg_text_destroy(t);
    }
    { // Words, including a script without spaces.
        std::u16string s = u"can't stop, now";
        size_t a, b;
        mg_word_at(u16(s), s.size(), 2, &a, &b);
        CHECK(a == 0 && b == 5);
        CHECK(mg_word_move(u16(s), s.size(), 0, true) == 5);
        CHECK(mg_word_move(u16(s), s.size(), 5, true) == 10);
        CHECK(mg_word_move(u16(s), s.size(), 15, false) == 12);
        CHECK(mg_word_move(u16(s), s.size(), 12, false) == 6);
        CHECK(mg_word_move(u16(s), s.size(), 15, true) == 15);
        CHECK(mg_word_move(u16(s), s.size(), 0, false) == 0);
        std::u16string zh = u"你好世界";
        mg_word_at(u16(zh), zh.size(), 0, &a, &b);
        CHECK(a == 0 && b == 2);
        std::u16string none; CHECK(mg_word_move(u16(none), 0, 0, true) == 0);
    }
    { // Pictures: from memory and from files, scaled, faded and darkened.
        const int n = 40;
        std::vector<uint32_t> px(n * n, 0), red(16 * 8, 0xFFFF0000);
        mg_image *image = mg_image_create(red.data(), 16, 8, 16 * 4);
        int w = 0, h = 0;
        mg_image_get_size(image, &w, &h);
        CHECK(w == 16 && h == 8);
        mg_canvas *c = mg_canvas_create_raster(px.data(), n, n, n * 4);
        mg_canvas_draw_image(c, image, {0, 0, 20, 20}, 6, 1, 0);
        mg_canvas_draw_image(c, image, {20, 0, 20, 20}, 0, 0.5f, 0);
        mg_canvas_draw_image(c, image, {0, 20, 20, 20}, 0, 1, 0.5f);
        mg_canvas_fill_gradient(c, {20, 20, 20, 20}, 0, {0, 0, 0, 1}, {1, 1, 1, 1});
        mg_canvas_destroy(c);
        mg_image_destroy(image);
        auto near = [](int a, int b) { return std::abs(a - b) <= 3; };
        CHECK(px[10 * n + 10] == 0xFFFF0000 && px[0] == 0);
        CHECK(near(px[10 * n + 30] >> 24, 128));
        CHECK(near(px[30 * n + 10] >> 16 & 255, 128) && px[30 * n + 10] >> 24 == 255);
        CHECK((px[21 * n + 30] & 255) < 25 && (px[38 * n + 30] & 255) > 230);

        FILE *f = std::fopen("/tmp/larkspur-test.svg", "w");
        std::fputs("<svg xmlns='http://www.w3.org/2000/svg' width='10' height='5'><rect width='10' height='5' fill='#00f'/></svg>", f);
        std::fclose(f);
        image = mg_image_load("/tmp/larkspur-test.svg", 64, 64);
        CHECK(image);
        if (image) { mg_image_get_size(image, &w, &h); CHECK(w == 64 && h == 64); mg_image_destroy(image); }
        f = std::fopen("/tmp/larkspur-test.png", "w"); std::fputs("\x89PNG\r\n\x1a\nnothing", f); std::fclose(f);
        CHECK(!mg_image_load("/tmp/larkspur-test.png", 64, 64) && !mg_image_load("/nonexistent", 64, 64));
        std::remove("/tmp/larkspur-test.svg"); std::remove("/tmp/larkspur-test.png");
    }
    { // A grid: cells on whole pixels, and lines that meet.
        mg_grid_font *f = mg_grid_font_create("JetBrains Mono", 12, 2);
        const mg_grid_metrics m = mg_grid_font_get_metrics(f);
        const int w = static_cast<int>(m.width * 2), h = static_cast<int>(m.height * 2), W = w * 4, H = h * 2;
        CHECK(m.width * 2 == static_cast<float>(w) && m.height * 2 == static_cast<float>(h) && m.underline + m.line_width <= m.height && m.baseline < m.underline);
        const auto draw = [&](std::vector<uint32_t> top, std::vector<uint32_t> bottom, bool wide = false) {
            std::vector<uint32_t> px(static_cast<size_t>(W * H), 0);
            mg_canvas *c = mg_canvas_create_raster(px.data(), W, H, static_cast<size_t>(W) * 4);
            mg_canvas_scale(c, 2, 2);
            for (int line = 0; line < 2; line++) {
                std::vector<mg_grid_glyph> g;
                for (uint32_t character : line ? bottom : top) g.push_back({character, static_cast<int32_t>(g.size()), false, false, wide, {1, 1, 1, 1}, nullptr, 0});
                mg_canvas_draw_grid(c, f, g.data(), g.size(), 0, m.height * static_cast<float>(line));
            }
            mg_canvas_destroy(c);
            return px;
        };
        const auto is_set = [&](const std::vector<uint32_t> &px, int x, int y) { return px[static_cast<size_t>(y * W + x)] >> 24 == 255; };
        // Two rows of crosses: the lines run from edge to edge.
        for (uint32_t cross : {0x253Cu, 0x254Bu}) {
            const auto px = draw({cross, cross, cross, cross}, {cross, cross, cross, cross});
            int rows = 0, columns = 0;
            for (int y = 0; y < H; y++) { bool all = true; for (int x = 0; x < W; x++) all &= is_set(px, x, y); rows += all; }
            for (int x = 0; x < W; x++) { bool all = true; for (int y = 0; y < H; y++) all &= is_set(px, x, y); columns += all; }
            CHECK(rows == (cross == 0x253C ? 2 * 2 : 2 * 4) && columns == (cross == 0x253C ? 4 * 2 : 4 * 4));
        }
        // A double frame has a hole in each corner, and its outer line goes round.
        auto px = draw({0x2554, 0x2550, 0x2550, 0x2557}, {0x255A, 0x2550, 0x2550, 0x255D});
        int x0 = 0, y0 = 0;
        while (x0 < W && !is_set(px, x0, h)) x0++;
        while (y0 < H && !is_set(px, w * 2, y0)) y0++;
        bool round = true;
        for (int x = x0; x < W - x0 - 1; x++) round &= is_set(px, x, y0);
        for (int y = y0; y < h; y++) round &= is_set(px, x0, y);
        CHECK(round && !is_set(px, x0 + 2, y0 + 2) && !is_set(px, x0 - 1, y0) && is_set(px, x0 + 6, y0 + 6));
        // Full and half blocks fill exactly that.
        px = draw({0x2588, 0x2584, 0x258C, 0x259A}, {});
        CHECK(is_set(px, 0, 0) && is_set(px, w - 1, h - 1) && !is_set(px, w, 0) && is_set(px, w, h - 1) && is_set(px, w * 2, 0) && !is_set(px, w * 3 - 1, 0) && is_set(px, w * 4 - 1, h - 1) && !is_set(px, w * 4 - 1, 0));
        // Letters from this font and another one, marks, and a coloured picture.
        const auto ink = [&](const std::vector<uint32_t> &p, int from, int to) { int n = 0; for (int y = 0; y < h; y++) for (int x = from; x < to; x++) n += p[static_cast<size_t>(y * W + x)] >> 24 > 128; return n; };
        px = draw({'A', ' ', 0x2714}, {});
        CHECK(ink(px, 0, w) > 20 && ink(px, w, w * 2) == 0 && ink(px, w * 2, w * 3) > 20 && ink(px, w * 3, W) == 0);
        px = draw({0x1F600}, {}, true);
        bool coloured = false;
        for (int x = 0; x < w * 2; x++) { const uint32_t p = px[static_cast<size_t>(h / 2 * W + x)]; coloured |= std::abs(static_cast<int>(p & 255) - static_cast<int>(p >> 16 & 255)) > 60; }
        CHECK(coloured && ink(px, 0, w) > 50 && ink(px, w, w * 2) > 50 && ink(px, w * 2, W) == 0);
        {
            std::vector<uint32_t> marked(static_cast<size_t>(W * H), 0);
            const uint32_t marks[] = {0x301, 0x323};
            mg_canvas *c = mg_canvas_create_raster(marked.data(), W, H, static_cast<size_t>(W) * 4);
            mg_canvas_scale(c, 2, 2);
            const mg_grid_glyph g[] = {{'e', 0, false, false, false, {1, 1, 1, 1}, marks, 1}, {'e', 1, false, false, false, {1, 1, 1, 1}, marks, 2}, {'e', 2, true, true, false, {1, 1, 1, 1}, nullptr, 0}};
            mg_canvas_draw_grid(c, f, g, 3, 0, 0);
            mg_canvas_destroy(c);
            CHECK(ink(marked, 0, w) > ink(marked, w * 2, w * 3) / 2 && ink(marked, w, w * 2) > ink(marked, 0, w));
        }
        mg_grid_font_destroy(f);
        char *names = mg_fixed_font_families();
        CHECK(std::string(names).find("JetBrains Mono\n") != std::string::npos && std::string(names).find("Inter") == std::string::npos);
        mg_free_string(names);
    }
    { // Pictures of a film: red on the left, blue on the right, turned once clockwise.
        std::vector<uint8_t> light(16 * 8), colour(16 * 4);
        for (int y = 0; y < 8; y++) for (int x = 0; x < 16; x++) light[static_cast<size_t>(y * 16 + x)] = x < 8 ? 63 : 32;
        for (int y = 0; y < 4; y++) for (int x = 0; x < 8; x++) { colour[static_cast<size_t>(y * 16 + x * 2)] = x < 4 ? 102 : 240; colour[static_cast<size_t>(y * 16 + x * 2 + 1)] = x < 4 ? 240 : 118; }
        static int released = 0;
        mg_frame_planes planes{{light.data(), colour.data(), nullptr}, {16, 16, 0}, 16, 8, 2, 2, 709, false, 1};
        mg_frame *frame = mg_frame_create(&planes, [](void *) { released++; }, nullptr);
        std::vector<uint32_t> px(8 * 16, 0);
        mg_canvas *c = mg_canvas_create_raster(px.data(), 8, 16, 32);
        mg_canvas_draw_frame(c, frame, {0, 0, 8, 16}, 0);
        mg_canvas_destroy(c);
        const auto near = [](uint32_t a, uint32_t b) { for (int s = 0; s < 24; s += 8) if (std::abs(int(a >> s & 255) - int(b >> s & 255)) > 4) return false; return true; };
        CHECK(near(px[8 * 3 + 4], 0xffff0000) && near(px[8 * 12 + 4], 0xff0000ff));
        mg_frame_destroy(frame);
        CHECK(released == 1);
        planes.planes[1] = nullptr;
        CHECK(!mg_frame_create(&planes, nullptr, nullptr));
    }
    { // Films in HDR (PQ): gray of 50 nits stays as it is, 1000 nits is white, in 16 bits on the
      // processor and in 8 with the formula of the graphics chip alike.
        const auto pq = [](double nits) { const double y = std::pow(nits / 10000, 0.1593017578125); return std::pow((0.8359375 + 18.8515625 * y) / (1 + 18.6875 * y), 78.84375); };
        const double dim = 16. / 255 + pq(50) * 219 / 255, bright = 16. / 255 + pq(1000) * 219 / 255;
        const int expected = int(std::lround(std::pow(50. / 203, 1 / 2.4) * 255));
        for (bool deep : {true, false}) {
            const int top = deep ? 65535 : 255, size = deep ? 2 : 1;
            std::vector<uint8_t> light(size_t(16 * 8 * size)), colour(size_t(16 * 4 * size));
            const auto put = [&](std::vector<uint8_t> &to, size_t at, double v) { const int n = int(std::lround(v * top)); if (deep) { to[at * 2] = uint8_t(n & 255); to[at * 2 + 1] = uint8_t(n >> 8); } else to[at] = uint8_t(n); };
            for (size_t y = 0; y < 8; y++) for (size_t x = 0; x < 16; x++) put(light, y * 16 + x, x < 8 ? dim : bright);
            for (size_t i = 0; i < 16 * 4; i++) put(colour, i, 128. / 255);
            mg_frame_planes planes{{light.data(), colour.data(), nullptr}, {size_t(16 * size), size_t(16 * size), 0}, 16, 8, 2, 2, 2020, false, 0, 1, 1000, deep};
            mg_frame *frame = mg_frame_create(&planes, nullptr, nullptr);
            std::vector<uint32_t> px(16 * 8, 0);
            mg_canvas *c = mg_canvas_create_raster(px.data(), 16, 8, 64);
            mg_canvas_draw_frame(c, frame, {0, 0, 16, 8}, 0);
            mg_canvas_destroy(c);
            mg_frame_destroy(frame);
            const auto gray = [](uint32_t p, int v) { for (int s = 0; s < 24; s += 8) if (std::abs(int(p >> s & 255) - v) > 3) return false; return true; };
            const bool good = gray(px[16 * 4 + 3], expected) && gray(px[16 * 4 + 12], 255);
            CHECK(good);
            if (!good) std::printf("  %s bits: %08x %08x, wanted gray %d and white\n", deep ? "16" : "8", px[16 * 4 + 3], px[16 * 4 + 12], expected);
        }
    }
    // Text in several styles, with a picture in it.
    {
        const std::u16string s = u"Plain bold \uFFFC and more words that need a second line";
        const mg_color black{0, 0, 0, 1}, none{0, 0, 0, 0};
        mg_text_run runs[4] = {{0, 6, "Noto Serif,Inter", 16, 400, true, false, false, black, none, 0, 0, 1.5f, false, 0, 0, 0},
                               {6, 11, "Inter", 16, 700, false, true, false, black, none, 0, 0, 1.5f, false, 0, 0, 0},
                               {11, 12, "Inter", 16, 400, false, false, false, black, none, 0, 0, 1.5f, true, 60, 80, 10},
                               {12, s.size(), "Inter", 16, 400, false, false, false, black, none, 0, 0, 1.5f, false, 0, 0, 0}};
        mg_paragraph_style style{MG_ALIGN_LEFT, false, false, false};
        mg_text *t = mg_text_create_runs(u16(s), s.size(), runs, 4, &style, 300);
        mg_text_line lines[4];
        CHECK(mg_text_lines(t, lines, 4) == 2 && lines[0].start == 0 && lines[1].end == s.size() && lines[0].end == lines[1].start);
        CHECK(lines[0].height > 79 && lines[0].height < 100 && std::abs(lines[1].height - 24) < 1.5f);
        mg_rect box;
        CHECK(mg_text_range_rects(t, 11, 12, &box, 1) == 1 && std::abs(box.width - 60) < 1 && box.x > 60 && box.x < 120);
        float longest, narrowest;
        mg_text_widths(t, &longest, &narrowest);
        CHECK(longest > 350 && narrowest >= 59 && narrowest < 80);
        mg_text_set_width(t, 1000);
        CHECK(mg_text_lines(t, lines, 4) == 1);
        mg_text_destroy(t);
        mg_text *empty = mg_text_create_runs(u16(s), 0, runs, 0, &style, 300);
        mg_text_widths(empty, &longest, &narrowest);
        CHECK(longest == 0);
        mg_text_destroy(empty);
    }
    // A PDF document of two pages, with text that stays text and a link.
    {
        mg_pdf *pdf = mg_pdf_create("Test “Title”", "Someone");
        CHECK(pdf != nullptr);
        mg_canvas *page = mg_pdf_begin_page(pdf, 595, 842);
        CHECK(page != nullptr && mg_pdf_begin_page(pdf, 595, 842) == nullptr);
        mg_canvas_fill(page, {72, 72, 100, 50}, 6, {0.2f, 0.4f, 0.8f, 1});
        mg_text *t = make(u"Printed words");
        mg_text_draw(t, page, 72, 200);
        mg_text_destroy(t);
        mg_canvas_link(page, {72, 200, 100, 20}, "https://example.org/");
        mg_pdf_end_page(pdf);
        mg_canvas *second = mg_pdf_begin_page(pdf, 842, 595);
        CHECK(second != nullptr);
        // Backdrop effects have nothing to read on paper, and must not fail.
        if (second) mg_canvas_blur(second, {0, 0, 200, 200}, 10, 8);
        size_t size = 0;
        char *bytes = static_cast<char *>(mg_pdf_finish(pdf, &size));
        const std::string doc(bytes ? bytes : "", size);
        CHECK(size > 1000 && doc.rfind("%PDF-", 0) == 0 && doc.find("%%EOF") != std::string::npos);
        CHECK(doc.find("/Count 2") != std::string::npos && doc.find("/ToUnicode") != std::string::npos);
        CHECK(doc.find("example.org") != std::string::npos);
        mg_pdf_free(bytes);
        CHECK(mg_pdf_finish(nullptr, &size) == nullptr && size == 0);
    }
    std::printf(failures ? "%d FAILED\n" : "graphics: all passed\n", failures);
    return failures != 0;
}
