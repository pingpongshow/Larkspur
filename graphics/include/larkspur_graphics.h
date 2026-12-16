/*
 * Larkspur graphics: 2D drawing and text for the UI toolkit.
 *
 * A plain C interface over Skia, so that callers in any language depend on this
 * header and not on Skia's unstable C++ one. All functions must be called from
 * one thread. Colours are sRGB, not premultiplied. Text offsets are in UTF-16
 * code units. Lengths are in points; the canvas scale maps them to pixels.
 */
#ifndef LARKSPUR_GRAPHICS_H
#define LARKSPUR_GRAPHICS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if defined(__cplusplus)
extern "C" {
#endif

#define MG_API __attribute__((visibility("default")))

typedef struct mg_context mg_context;
typedef struct mg_window mg_window;
typedef struct mg_canvas mg_canvas;
typedef struct mg_text mg_text;
typedef struct mg_path mg_path;
typedef struct mg_image mg_image;

typedef struct { float x, y, width, height; } mg_rect;
typedef struct { int32_t x, y, width, height; } mg_irect;
typedef struct { float r, g, b, a; } mg_color;

/* ---- GPU ---- */

/* Opens the GPU for a Wayland connection (a wl_display). NULL when there is no
 * usable GPU; draw with mg_canvas_create_raster instead. */
MG_API mg_context *mg_context_create(void *wl_display);
MG_API void mg_context_destroy(mg_context *);
/* For logs, e.g. "AMD Radeon Vega 8". Owned by the context. */
MG_API const char *mg_context_renderer(const mg_context *);

/* GPU buffers for one wl_surface. Destroy before the wl_surface. */
MG_API mg_window *mg_window_create(mg_context *, void *wl_surface, int32_t width, int32_t height);
MG_API void mg_window_destroy(mg_window *);
MG_API void mg_window_resize(mg_window *, int32_t width, int32_t height);

/* Starts a frame. `age` is how many frames old the buffer's content is, or 0 if
 * it is undefined and everything must be drawn. NULL means the GPU was lost:
 * destroy the window and context. The canvas is valid until mg_window_end. */
MG_API mg_canvas *mg_window_begin(mg_window *, int32_t *age);
/* Sends the frame. `damage` is in pixels with a top-left origin; with a count
 * of 0 the whole frame changed. Returns false when the GPU was lost. */
MG_API bool mg_window_end(mg_window *, const mg_irect *damage, int32_t count);

/* ---- Software drawing ---- */

/* Draws into premultiplied BGRA memory. The pixels must outlive the canvas. */
MG_API mg_canvas *mg_canvas_create_raster(void *pixels, int32_t width, int32_t height, size_t stride);
MG_API void mg_canvas_destroy(mg_canvas *); /* Raster canvases only. */

/* ---- PDF documents ---- */

/* Pages drawn with the same commands as the screen. Text stays text that can
 * be searched and copied; only the letters that are used are embedded, as
 * shapes for OpenType fonts with PostScript outlines. Lengths are in points
 * of 1/72 inch. NULL if it can't be made. */
typedef struct mg_pdf mg_pdf;
MG_API mg_pdf *mg_pdf_create(const char *title, const char *author);
/* The canvas is valid until mg_pdf_end_page; one page at a time. */
MG_API mg_canvas *mg_pdf_begin_page(mg_pdf *, float width, float height);
MG_API void mg_pdf_end_page(mg_pdf *);
/* Ends the document and frees it. The bytes are freed with mg_pdf_free. */
MG_API void *mg_pdf_finish(mg_pdf *, size_t *size);
MG_API void mg_pdf_free(void *);
/* A place on a PDF page that opens an address. Nothing on other canvases. */
MG_API void mg_canvas_link(mg_canvas *, mg_rect, const char *url);

/* ---- Canvas ---- */

MG_API void mg_canvas_save(mg_canvas *);
MG_API void mg_canvas_restore(mg_canvas *);
MG_API void mg_canvas_translate(mg_canvas *, float x, float y);
MG_API void mg_canvas_scale(mg_canvas *, float x, float y);
MG_API void mg_canvas_rotate(mg_canvas *, float degrees);
MG_API void mg_canvas_clip(mg_canvas *, mg_rect, float radius);
/* Clips to whole pixels, ignoring the current scale. */
MG_API void mg_canvas_clip_pixels(mg_canvas *, mg_irect);
MG_API void mg_canvas_clear(mg_canvas *, mg_color);
MG_API void mg_canvas_fill(mg_canvas *, mg_rect, float radius, mg_color);
/* The line runs inside the rectangle's edge. */
MG_API void mg_canvas_stroke(mg_canvas *, mg_rect, float radius, float width, mg_color);
MG_API void mg_canvas_line(mg_canvas *, float x0, float y0, float x1, float y1, float width, mg_color);

/* A soft shadow of a rectangle, fading out over about `blur`. */
MG_API void mg_canvas_shadow(mg_canvas *, mg_rect, float radius, float blur, mg_color);

/* A shape given as SVG path data. NULL if it cannot be read. */
MG_API mg_path *mg_path_create(const char *svg);
MG_API void mg_path_destroy(mg_path *);
MG_API void mg_canvas_fill_path(mg_canvas *, const mg_path *, mg_color);
/* Lines have round ends and corners. */
MG_API void mg_canvas_stroke_path(mg_canvas *, const mg_path *, float width, mg_color);

/* Colours that change evenly from the top of the shape to its bottom. */
MG_API void mg_canvas_fill_gradient(mg_canvas *, mg_rect, float radius, mg_color top, mg_color bottom);
MG_API void mg_canvas_fill_path_gradient(mg_canvas *, const mg_path *, mg_color top, mg_color bottom);

/* What is drawn until the matching mg_canvas_restore fades as one picture. */
MG_API void mg_canvas_save_group(mg_canvas *, float opacity);
/* The same, where all of it casts one shadow, this far down. */
MG_API void mg_canvas_save_shadow(mg_canvas *, float y, float blur, mg_color);

/* Blurs what was drawn here so far. */
MG_API void mg_canvas_blur(mg_canvas *, mg_rect, float radius, float amount);

/* ---- Pictures ---- */

/* Reads a PNG, JPEG, WebP or SVG file. It is made smaller if needed to fit into
 * the given size in pixels, and keeps its shape; only an SVG fills that size,
 * with space around it. NULL if it cannot be read. This and the next two can be
 * called from any thread. */
MG_API mg_image *mg_image_load(const char *path, int32_t width, int32_t height);
/* The same for a file that is in memory. */
MG_API mg_image *mg_image_read(const void *data, size_t size, int32_t width, int32_t height);
/* The size of such a file without reading all of it, as it is to be seen: a
 * camera may have been held sideways. A drawing (SVG) can be shown at any size. */
MG_API bool mg_image_measure(const void *data, size_t size, int32_t *width, int32_t *height, bool *is_drawing);
/* Its premultiplied BGRA pixels; they go with the image. */
MG_API const void *mg_image_pixels(const mg_image *, size_t *stride);
typedef enum { MG_PNG, MG_JPEG, MG_WEBP } mg_format;
/* Writes premultiplied BGRA pixels into a file. `quality` goes up to 100, which
 * for WebP means without any loss; PNG never has one. */
MG_API bool mg_pixels_write(const void *pixels, int32_t width, int32_t height, size_t stride, const char *path, mg_format format, float quality);
/* Copies premultiplied BGRA pixels. */
MG_API mg_image *mg_image_create(const void *pixels, int32_t width, int32_t height, size_t stride);
/* Writes a PNG file. `texts` has `count` pairs of a name and a value, which are
 * kept in the file. */
MG_API bool mg_image_save(const mg_image *, const char *path, const char *const *texts, int32_t count);
MG_API void mg_image_destroy(mg_image *);
MG_API void mg_image_get_size(const mg_image *, int32_t *width, int32_t *height);
/* Stretches it over the rectangle, with rounded corners. `shade` darkens it, up
 * to black at 1. */
MG_API void mg_canvas_draw_image(mg_canvas *, const mg_image *, mg_rect, float radius, float opacity, float shade);

/* ---- Films ---- */

/* One picture of a film as decoders give them: light in the first plane, colour
 * in the next two, or in the second one alone with both parts of it in turn. */
typedef struct mg_frame mg_frame;
/* A plane that lies on the graphics chip already, as the kernel hands it around. */
typedef struct {
    int32_t fd;
    uint32_t format, offset, pitch;
    uint64_t modifier;
} mg_shared_plane;
typedef struct mg_frame_planes mg_frame_planes;
struct mg_frame_planes {
    const uint8_t *planes[3];
    size_t strides[3];
    int32_t width, height;
    /* How many pixels share one colour, 1 or 2 in each direction. */
    int32_t down_x, down_y;
    /* 601, 709 or 2020. */
    int32_t matrix;
    bool is_full_range;
    /* Quarter turns clockwise before it is seen. */
    int32_t turns;
    /* How light is written: 0 as usual, 1 PQ (SMPTE 2084) or 2 HLG, the two of
     * films in high dynamic range (HDR). Those are brought into what a usual
     * screen shows. `peak` is the brightest of the film in nits, 0 if not known. */
    int32_t transfer;
    float peak;
    /* `planes` hold 16 bits a sample, of the whole range, instead of 8. */
    bool is_deep;
    /* Instead of `planes`, light and colour on the graphics chip. `load` then fetches
     * them into memory, for where they cannot be used: it sets `planes` and what
     * belongs to them, and may take its time. */
    bool is_shared;
    mg_shared_plane shared[2];
    bool (*load)(void *owner, mg_frame_planes *);
};
/* Whether frames on the graphics chip can be drawn from there. Not any more once it
 * did not work. */
MG_API bool mg_frames_can_be_shared(void);
/* The planes have to stay until `release` is called. NULL if this cannot be one,
 * and then nothing is released. */
MG_API mg_frame *mg_frame_create(const mg_frame_planes *, void (*release)(void *), void *owner);
/* Only where it was drawn. */
MG_API void mg_frame_destroy(mg_frame *);
/* Its colours as BGRA, not turned. */
MG_API void mg_frame_read(mg_frame *, uint32_t *pixels);
MG_API void mg_canvas_draw_frame(mg_canvas *, mg_frame *, mg_rect, float radius);

/* ---- Sheets ---- */

/* A picture that another program draws, and changes without telling: it only knows
 * where it is. Use it on one thread, with the same graphics context in use. */
typedef struct mg_sheet mg_sheet;
/* `format` as the kernel calls it, XR24 or AR24. The files have to stay open as long
 * as it exists. Without planes it gets its pixels from mg_sheet_set_pixels. */
MG_API mg_sheet *mg_sheet_create(int32_t width, int32_t height, uint32_t format, const mg_shared_plane *planes, int32_t count);
MG_API void mg_sheet_destroy(mg_sheet *);
/* Copies premultiplied BGRA pixels. */
MG_API void mg_sheet_set_pixels(mg_sheet *, const void *pixels, size_t stride);
/* Draws a part of it, given in its pixels. False if that is not possible here. */
MG_API bool mg_canvas_draw_sheet(mg_canvas *, mg_sheet *, mg_rect from, mg_rect to, float opacity);
/* What a sheet can be made of here, as pairs, and the file of the graphics chip. */
MG_API int32_t mg_sheet_formats(uint32_t *formats, uint64_t *modifiers, int32_t most);
MG_API const char *mg_sheet_device(void);

/* ---- Text ---- */

/* A typeface straight from its file, installed or not. `index` counts those in
 * the file; its upper half is the number of a named style of a variable one, as
 * fontconfig has it. NULL if the file is none or damaged. */
typedef struct mg_font mg_font;
MG_API mg_font *mg_font_open(const char *path, int32_t index);
MG_API void mg_font_destroy(mg_font *);
MG_API bool mg_font_has(const mg_font *, uint32_t character);
MG_API int32_t mg_font_glyph_count(const mg_font *);
/* The characters it has, in order. Returns how many; writes at most `capacity`. */
MG_API size_t mg_font_characters(const mg_font *, uint32_t *out, size_t capacity);
/* One of its tables as it is in the file. Returns its size; writes at most `capacity` bytes. */
MG_API size_t mg_font_table(const mg_font *, uint32_t tag, uint8_t *out, size_t capacity);
/* One character, in the middle of a rectangle and on a common baseline. */
MG_API void mg_canvas_draw_character(mg_canvas *, const mg_font *, uint32_t character, float size, mg_rect, mg_color);

/* Leading and trailing follow the direction of the text itself. */
typedef enum { MG_ALIGN_LEADING, MG_ALIGN_CENTER, MG_ALIGN_TRAILING, MG_ALIGN_LEFT, MG_ALIGN_RIGHT } mg_align;

typedef struct {
    const char *family;   /* Falls back per character when a glyph is missing. */
    float size;
    int32_t weight;       /* 100 to 900 */
    mg_color color;
    mg_align align;
    int32_t max_lines;    /* 0 for no limit; a limit ends in an ellipsis. */
    float tab_width;      /* Tabs reach to the next multiple; 0 draws them as spaces. */
    const mg_font *font;  /* In place of `family`, and then only this one: what it lacks is a box. */
} mg_text_style;

typedef struct {
    float width;          /* Of the longest line. */
    float height;
    float baseline;       /* Of the first line, from the top. */
    int32_t lines;
    bool truncated;
} mg_text_metrics;

/* `utf16` is not kept. An underlined range marks text being composed by an
 * input method; pass an empty range for none. The paragraph direction follows
 * its first strong character. */
MG_API mg_text *mg_text_create(const uint16_t *utf16, size_t length, const mg_text_style *,
                               size_t underline_start, size_t underline_end, float max_width);

/* ---- Text in several styles ---- */
typedef struct {
    size_t start, end;    /* Which part of the text, in UTF-16 units. Runs follow each other without gaps. */
    const char *families; /* Names with commas between them; the first that has a character draws it. */
    float size;
    int32_t weight;
    bool italic, underline, strike;
    mg_color color;
    mg_color background;  /* None if its alpha is 0. */
    float raise;          /* Above the line, for superscripts; negative for subscripts. */
    float spacing;        /* Between letters. */
    float line_height;    /* Compared with the size of the font; 0 for what the font wants. */
    /* Room for something else in place of the text, which is one character then.
     * `box_below` is how much of it is below the line of the letters. */
    bool is_box;
    float box_width, box_height, box_below;
} mg_text_run;

typedef struct {
    mg_align align;
    bool justified;       /* Both sides are straight, but for the last line. */
    bool rtl;
    bool no_wrap;
} mg_paragraph_style;

typedef struct {
    size_t start, end;
    float top, height, baseline, left, width;
} mg_text_line;

MG_API mg_text *mg_text_create_runs(const uint16_t *utf16, size_t length, const mg_text_run *, size_t count,
                                    const mg_paragraph_style *, float max_width);
/* Breaks its lines again for another width. */
MG_API void mg_text_set_width(mg_text *, float max_width);
/* How wide it is in one line, and how narrow it can get without breaking a word. */
MG_API void mg_text_widths(const mg_text *, float *longest, float *narrowest);
/* Returns how many lines there are; writes at most `capacity`. */
MG_API size_t mg_text_lines(const mg_text *, mg_text_line *out, size_t capacity);

MG_API void mg_text_destroy(mg_text *);
MG_API mg_text_metrics mg_text_get_metrics(const mg_text *);
MG_API void mg_text_draw(mg_text *, mg_canvas *, float x, float y);
MG_API void mg_text_set_color(mg_text *, mg_color);

/* A caret position: the x of its left edge and the line it is on. */
MG_API mg_rect mg_text_caret(mg_text *, size_t offset);
/* The closest offset between two characters to a point. */
MG_API size_t mg_text_offset_at(mg_text *, float x, float y);
/* True if the character at `offset` runs right to left. */
MG_API bool mg_text_is_rtl_at(mg_text *, size_t offset);
/* Boxes covering a range. Returns how many exist; writes at most `capacity`. */
MG_API size_t mg_text_range_rects(mg_text *, size_t start, size_t end, mg_rect *out, size_t capacity);

/* ---- Characters in a grid of equal cells, as in a terminal ---- */

typedef struct mg_grid_font mg_grid_font;

typedef struct {
    float width, height;  /* Of a cell. Whole pixels at the scale it was made for. */
    float baseline;       /* From the top of the cell. */
    float underline;      /* The top of a line below the text, and how thick it is. */
    float line_width;
} mg_grid_metrics;

typedef struct {
    uint32_t character;
    int32_t column;
    bool bold, italic, wide;  /* A wide one takes two cells. */
    mg_color color;
    const uint32_t *extra;    /* Marks and other parts that join it. */
    int32_t extra_count;
} mg_grid_glyph;

/* NULL only if there are no fonts at all. */
MG_API mg_grid_font *mg_grid_font_create(const char *family, float size, float scale);
MG_API void mg_grid_font_destroy(mg_grid_font *);
MG_API mg_grid_metrics mg_grid_font_get_metrics(const mg_grid_font *);
/* Draws a line of them, with the top left corner of column 0 at a whole pixel. */
MG_API void mg_canvas_draw_grid(mg_canvas *, mg_grid_font *, const mg_grid_glyph *, size_t count, float x, float y);

/* The names of the fonts made for this, one per line. Release with
 * mg_free_string. */
MG_API char *mg_fixed_font_families(void);
MG_API void mg_free_string(char *);

/* ---- Text boundaries (Unicode rules, dictionary-based where needed) ---- */

/* The start and end of the word, space or punctuation run around `offset`. */
MG_API void mg_word_at(const uint16_t *utf16, size_t length, size_t offset, size_t *start, size_t *end);
/* Where a word-wise move lands: the end of the next word or the start of the
 * previous one, skipping spaces and punctuation. */
MG_API size_t mg_word_move(const uint16_t *utf16, size_t length, size_t offset, bool forward);

#if defined(__cplusplus)
}
#endif
#endif
