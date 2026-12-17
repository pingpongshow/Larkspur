/* Reads PDF documents for Preview. Such files come from anywhere, and reading
 * them takes a lot of code, so this is a program of its own that can do nothing
 * else: no network, no other programs, no files but this one and the fonts.
 * If it fails, only the document is gone from the window.
 *
 *   larkspur-pages FILE
 *
 * Each line of input is a question, with tabs between its words. The answer is
 * `ok LENGTH` or `error LENGTH` in a line, and that many bytes after it.
 * Places are in points from the top left of a page as it is shown.
 *
 *   open PASSWORD             what there is to know, as JSON
 *   render PAGE TURN SCALE X Y W H   a part in pixels, as premultiplied BGRA; the
 *                             page turned by 0 to 3 quarters to the right
 *   text PAGE                 its text, and a box for each character, as JSON
 *   links PAGE                where one can click, as JSON
 *   mark PAGE KIND COLOR BOXES  highlight, underline or strike; x1,y1,x2,y2 each
 *   marks PAGE                those that are there, as JSON
 *   unmark PAGE X Y           removes the one there, and tells which it was
 *   stamp PAGE X1 Y1 X2 Y2 W H PIXELS   a picture on the page, as what was drawn
 *                             there is saved: W by H pixels of premultiplied
 *                             ARGB in the order of the machine, in base64
 *   note PAGE X Y COLOR TEXT [keep]  a note at a place; its text in base64. With
 *                             keep it stays, as one that was taken away comes back
 *   clean                     takes away the stamps and notes added since the last
 *                             time, once the document with them was saved
 *   save                      the document with its marks, as PDF
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poppler.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include "lock.h"

static PopplerDocument *document;
/* Stamps and notes that are there only for one saving, and their pages. */
static GPtrArray *added, *added_pages;

/* ---- Answers ---- */

static void answer(const char *word, const void *data, size_t size) {
    printf("%s %zu\n", word, size);
    fwrite(data, 1, size, stdout);
    fflush(stdout);
}
static void fail(const char *why) { answer("error", why, strlen(why)); }

static void put_string(GString *out, const char *text) {
    char *valid = g_utf8_make_valid(text ? text : "", -1);
    g_string_append_c(out, '"');
    for (const unsigned char *p = (const unsigned char *)valid; *p; p++) {
        if (*p == '"' || *p == '\\') g_string_append_printf(out, "\\%c", *p);
        else if (*p < 32) g_string_append_printf(out, "\\u%04x", *p);
        else g_string_append_c(out, (char)*p);
    }
    g_string_append_c(out, '"');
    g_free(valid);
}
/* JSON has points in its numbers, whatever the language. */
static void put_number(GString *out, double value) {
    char text[G_ASCII_DTOSTR_BUF_SIZE];
    if (!(value > -1e9 && value < 1e9)) value = 0;
    g_string_append(out, g_ascii_formatd(text, sizeof text, "%.2f", value));
}
static void put_box(GString *out, double x1, double y1, double x2, double y2) {
    double all[] = {MIN(x1, x2), MIN(y1, y2), MAX(x1, x2), MAX(y1, y2)};
    for (int i = 0; i < 4; i++) { g_string_append_c(out, i ? ',' : '['); put_number(out, all[i]); }
    g_string_append_c(out, ']');
}
static void finish(GString *out) { answer("ok", out->str, out->len); g_string_free(out, TRUE); }

/* ---- Questions ---- */

static PopplerPage *page_at(const char *number) {
    int i = number ? atoi(number) : -1;
    return document && i >= 0 && i < poppler_document_get_n_pages(document) ? poppler_document_get_page(document, i) : NULL;
}

/* Where an entry leads to, as a page and a height on it. */
static void put_target(GString *out, PopplerAction *action) {
    if (action && action->type == POPPLER_ACTION_URI) {
        g_string_append(out, ",\"uri\":");
        put_string(out, action->uri.uri);
    } else if (action && action->type == POPPLER_ACTION_GOTO_DEST && action->goto_dest.dest) {
        PopplerDest *dest = action->goto_dest.dest, *found = NULL;
        if (dest->type == POPPLER_DEST_NAMED) dest = found = poppler_document_find_dest(document, dest->named_dest);
        if (dest && dest->page_num >= 1 && dest->page_num <= poppler_document_get_n_pages(document)) {
            double width, height;
            PopplerPage *page = poppler_document_get_page(document, dest->page_num - 1);
            poppler_page_get_size(page, &width, &height);
            g_object_unref(page);
            g_string_append_printf(out, ",\"page\":%d,\"y\":", dest->page_num - 1);
            put_number(out, dest->change_top ? CLAMP(height - dest->top, 0, height) : 0);
        }
        if (found) poppler_dest_free(found);
    }
}
static void put_outline(GString *out, PopplerIndexIter *at, int level, int *count) {
    if (!at || level > 12) return;
    do {
        PopplerAction *action = poppler_index_iter_get_action(at);
        if (++*count > 20000) { poppler_action_free(action); return; }
        g_string_append(out, *count > 1 ? ",{\"title\":" : "{\"title\":");
        put_string(out, action ? action->any.title : "");
        g_string_append_printf(out, ",\"level\":%d", level);
        put_target(out, action);
        g_string_append_c(out, '}');
        if (action) poppler_action_free(action);
        PopplerIndexIter *child = poppler_index_iter_get_child(at);
        put_outline(out, child, level + 1, count);
        if (child) poppler_index_iter_free(child);
    } while (poppler_index_iter_next(at));
}

/* From a file in memory: the library crashes on a wrong password if it gets the bytes themselves. */
static void ask_open(int file, const char *password) {
    GError *error = NULL;
    g_clear_object(&document);
    document = poppler_document_new_from_fd(dup(file), password && *password ? password : NULL, &error);
    if (!document && password && *password) {
        /* With a wrong password it says that the document is damaged. Without any it tells the truth. */
        g_clear_error(&error);
        document = poppler_document_new_from_fd(dup(file), NULL, &error);
    }
    if (!document) {
        fail(g_error_matches(error, POPPLER_ERROR, POPPLER_ERROR_ENCRYPTED) ? "password" : error ? error->message : "damaged");
        g_clear_error(&error);
        return;
    }
    int count = poppler_document_get_n_pages(document);
    GString *out = g_string_new("{\"pages\":[");
    for (int i = 0; i < count; i++) {
        double width = 612, height = 792;
        PopplerPage *page = poppler_document_get_page(document, i);
        char *label = NULL;
        if (page) {
            poppler_page_get_size(page, &width, &height);
            label = poppler_page_get_label(page);
            g_object_unref(page);
        }
        g_string_append(out, i ? ",{\"width\":" : "{\"width\":");
        put_number(out, CLAMP(width, 1, 20000));
        g_string_append(out, ",\"height\":");
        put_number(out, CLAMP(height, 1, 20000));
        g_string_append(out, ",\"label\":");
        put_string(out, label);
        g_string_append_c(out, '}');
        g_free(label);
    }
    char *title = poppler_document_get_title(document), *author = poppler_document_get_author(document);
    g_string_append(out, "],\"title\":");
    put_string(out, title);
    g_string_append(out, ",\"author\":");
    put_string(out, author);
    PopplerPermissions may = poppler_document_get_permissions(document);
    g_string_append_printf(out, ",\"mayCopy\":%s,\"mayChange\":%s,\"outline\":[", may & POPPLER_PERMISSIONS_OK_TO_COPY ? "true" : "false", may & POPPLER_PERMISSIONS_OK_TO_MODIFY ? "true" : "false");
    g_free(title);
    g_free(author);
    int entries = 0;
    PopplerIndexIter *outline = poppler_index_iter_new(document);
    put_outline(out, outline, 0, &entries);
    if (outline) poppler_index_iter_free(outline);
    g_string_append(out, "]}");
    finish(out);
}

static void ask_render(PopplerPage *page, char **words) {
    double scale = g_ascii_strtod(words[1], NULL), across, down;
    int turn = atoi(words[0]) & 3, x = atoi(words[2]), y = atoi(words[3]), width = atoi(words[4]), height = atoi(words[5]);
    if (!(scale > 0 && scale < 200) || width < 1 || height < 1 || width > 8192 || height > 8192) return fail("size");
    cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, width, height);
    cairo_t *cairo = cairo_create(surface);
    cairo_set_source_rgb(cairo, 1, 1, 1);
    cairo_paint(cairo);
    cairo_translate(cairo, -x, -y);
    cairo_scale(cairo, scale, scale);
    poppler_page_get_size(page, &across, &down);
    if (turn == 1) cairo_translate(cairo, down, 0);
    else if (turn == 2) cairo_translate(cairo, across, down);
    else if (turn == 3) cairo_translate(cairo, 0, across);
    cairo_rotate(cairo, turn * G_PI / 2);
    poppler_page_render(page, cairo);
    cairo_surface_flush(surface);
    size_t size = (size_t)cairo_image_surface_get_stride(surface) * (size_t)height;
    if (cairo_surface_status(surface)) fail("memory");
    else answer("ok", cairo_image_surface_get_data(surface), size);
    cairo_destroy(cairo);
    cairo_surface_destroy(surface);
}

static void ask_text(PopplerPage *page) {
    char *text = poppler_page_get_text(page);
    PopplerRectangle *boxes = NULL;
    guint count = 0;
    poppler_page_get_text_layout(page, &boxes, &count);
    GString *out = g_string_new("{\"text\":");
    put_string(out, text);
    g_string_append(out, ",\"boxes\":[");
    for (guint i = 0; i < count; i++) {
        if (i) g_string_append_c(out, ',');
        put_box(out, boxes[i].x1, boxes[i].y1, boxes[i].x2, boxes[i].y2);
    }
    g_string_append(out, "]}");
    g_free(boxes);
    g_free(text);
    finish(out);
}

static void ask_links(PopplerPage *page) {
    double width, height;
    poppler_page_get_size(page, &width, &height);
    GList *links = poppler_page_get_link_mapping(page);
    GString *out = g_string_new("[");
    for (GList *at = links; at; at = at->next) {
        PopplerLinkMapping *link = at->data;
        g_string_append(out, at == links ? "{\"box\":" : ",{\"box\":");
        put_box(out, link->area.x1, height - link->area.y1, link->area.x2, height - link->area.y2);
        put_target(out, link->action);
        g_string_append_c(out, '}');
    }
    poppler_page_free_link_mapping(links);
    g_string_append_c(out, ']');
    finish(out);
}

static void ask_mark(PopplerPage *page, const char *kind, const char *color, const char *boxes) {
    double width, height;
    poppler_page_get_size(page, &width, &height);
    char **numbers = g_strsplit(boxes, ",", -1);
    guint count = g_strv_length(numbers) / 4;
    if (!count) { g_strfreev(numbers); return fail("boxes"); }
    GArray *quads = g_array_new(FALSE, TRUE, sizeof(PopplerQuadrilateral));
    PopplerRectangle all = {width, height, 0, 0};
    for (guint i = 0; i < count; i++) {
        double x1 = g_ascii_strtod(numbers[i * 4], NULL), top = height - g_ascii_strtod(numbers[i * 4 + 1], NULL);
        double x2 = g_ascii_strtod(numbers[i * 4 + 2], NULL), bottom = height - g_ascii_strtod(numbers[i * 4 + 3], NULL);
        PopplerQuadrilateral quad = {{x1, top}, {x2, top}, {x1, bottom}, {x2, bottom}};
        g_array_append_val(quads, quad);
        all.x1 = MIN(all.x1, x1); all.x2 = MAX(all.x2, x2); all.y1 = MIN(all.y1, bottom); all.y2 = MAX(all.y2, top);
    }
    g_strfreev(numbers);
    PopplerAnnot *mark = !strcmp(kind, "underline") ? poppler_annot_text_markup_new_underline(document, &all, quads)
        : !strcmp(kind, "strike") ? poppler_annot_text_markup_new_strikeout(document, &all, quads)
        : poppler_annot_text_markup_new_highlight(document, &all, quads);
    guint rgb = (guint)strtoul(color, NULL, 16);
    PopplerColor c = {(rgb >> 16 & 255) * 257, (rgb >> 8 & 255) * 257, (rgb & 255) * 257};
    poppler_annot_set_color(mark, &c);
    poppler_page_add_annot(page, mark);
    g_object_unref(mark);
    g_array_free(quads, TRUE);
    answer("ok", "", 0);
}

static void keep_added(PopplerPage *page, PopplerAnnot *annot) {
    if (!added) { added = g_ptr_array_new_with_free_func(g_object_unref); added_pages = g_ptr_array_new_with_free_func(g_object_unref); }
    g_ptr_array_add(added, g_object_ref(annot));
    g_ptr_array_add(added_pages, g_object_ref(page));
}

/* The page's box of points from the top, as PDF has it from the bottom. */
static PopplerRectangle from_top(PopplerPage *page, double x1, double y1, double x2, double y2) {
    double width, height;
    poppler_page_get_size(page, &width, &height);
    PopplerRectangle r = {MIN(x1, x2), height - MAX(y1, y2), MAX(x1, x2), height - MIN(y1, y2)};
    return r;
}

static void ask_stamp(PopplerPage *page, char **words) {
    double x1 = g_ascii_strtod(words[0], NULL), y1 = g_ascii_strtod(words[1], NULL), x2 = g_ascii_strtod(words[2], NULL), y2 = g_ascii_strtod(words[3], NULL);
    int w = atoi(words[4]), h = atoi(words[5]);
    if (w <= 0 || h <= 0 || w > 8192 || h > 8192) return fail("size");
    gsize size = 0;
    guchar *pixels = g_base64_decode(words[6], &size);
    int stride = cairo_format_stride_for_width(CAIRO_FORMAT_ARGB32, w);
    if (size != (gsize)w * (gsize)h * 4 || stride != w * 4) { g_free(pixels); return fail("pixels"); }
    cairo_surface_t *image = cairo_image_surface_create_for_data(pixels, CAIRO_FORMAT_ARGB32, w, h, stride);
    PopplerRectangle r = from_top(page, x1, y1, x2, y2);
    PopplerAnnot *stamp = poppler_annot_stamp_new(document, &r);
    poppler_annot_set_flags(stamp, POPPLER_ANNOT_FLAG_PRINT);
    /* Its picture is kept in the file only once it is on the page. */
    poppler_page_add_annot(page, stamp);
    keep_added(page, stamp);
    GError *error = NULL;
    gboolean done = poppler_annot_stamp_set_custom_image(POPPLER_ANNOT_STAMP(stamp), image, &error);
    cairo_surface_destroy(image);
    g_free(pixels);
    if (!done) { poppler_page_remove_annot(page, stamp); g_object_unref(stamp); fail(error ? error->message : "stamp"); g_clear_error(&error); return; }
    g_object_unref(stamp);
    answer("ok", "", 0);
}

static void ask_note(PopplerPage *page, const char *x, const char *y, const char *color, const char *text, bool keep) {
    double left = g_ascii_strtod(x, NULL), top = g_ascii_strtod(y, NULL);
    PopplerRectangle r = from_top(page, left, top, left + 20, top + 20);
    PopplerAnnot *note = poppler_annot_text_new(document, &r);
    gsize size = 0;
    guchar *decoded = g_base64_decode(text, &size);
    char *words = g_strndup((const char *)decoded, size);
    poppler_annot_set_contents(note, words);
    guint rgb = (guint)strtoul(color, NULL, 16);
    PopplerColor c = {(rgb >> 16 & 255) * 257, (rgb >> 8 & 255) * 257, (rgb & 255) * 257};
    poppler_annot_set_color(note, &c);
    poppler_annot_set_flags(note, POPPLER_ANNOT_FLAG_PRINT | POPPLER_ANNOT_FLAG_NO_ZOOM | POPPLER_ANNOT_FLAG_NO_ROTATE);
    poppler_page_add_annot(page, note);
    if (!keep) keep_added(page, note);
    g_object_unref(note);
    g_free(words);
    g_free(decoded);
    answer("ok", "", 0);
}

static void ask_clean(void) {
    for (guint i = 0; added && i < added->len; i++) poppler_page_remove_annot(added_pages->pdata[i], added->pdata[i]);
    if (added) { g_ptr_array_set_size(added, 0); g_ptr_array_set_size(added_pages, 0); }
    answer("ok", "", 0);
}

static const char *kind_of(PopplerAnnot *annot) {
    switch (poppler_annot_get_annot_type(annot)) {
    case POPPLER_ANNOT_HIGHLIGHT: return "highlight";
    case POPPLER_ANNOT_UNDERLINE: case POPPLER_ANNOT_SQUIGGLY: return "underline";
    case POPPLER_ANNOT_STRIKE_OUT: return "strike";
    default: return NULL;
    }
}
/* One box for each piece of text that a mark covers. */
static void put_mark(GString *out, PopplerAnnot *annot, double height) {
    PopplerColor *c = poppler_annot_get_color(annot);
    g_string_append_printf(out, "{\"kind\":\"%s\",\"color\":\"%02x%02x%02x\",\"boxes\":[", kind_of(annot), c ? c->red >> 8 : 255, c ? c->green >> 8 : 255, c ? c->blue >> 8 : 0);
    g_free(c);
    GArray *quads = poppler_annot_text_markup_get_quadrilaterals(POPPLER_ANNOT_TEXT_MARKUP(annot));
    for (guint i = 0; quads && i < quads->len; i++) {
        PopplerQuadrilateral q = g_array_index(quads, PopplerQuadrilateral, i);
        if (i) g_string_append_c(out, ',');
        put_box(out, MIN(MIN(q.p1.x, q.p2.x), MIN(q.p3.x, q.p4.x)), height - MAX(MAX(q.p1.y, q.p2.y), MAX(q.p3.y, q.p4.y)),
                MAX(MAX(q.p1.x, q.p2.x), MAX(q.p3.x, q.p4.x)), height - MIN(MIN(q.p1.y, q.p2.y), MIN(q.p3.y, q.p4.y)));
    }
    if (quads) g_array_free(quads, TRUE);
    g_string_append(out, "]}");
}

static void ask_marks(PopplerPage *page) {
    double width, height;
    poppler_page_get_size(page, &width, &height);
    GList *all = poppler_page_get_annot_mapping(page);
    GString *out = g_string_new("[");
    for (GList *at = all; at; at = at->next) {
        PopplerAnnot *annot = ((PopplerAnnotMapping *)at->data)->annot;
        if (poppler_annot_get_annot_type(annot) == POPPLER_ANNOT_TEXT) {
            /* A note, with what it says, where it is. */
            PopplerRectangle r;
            poppler_annot_get_rectangle(annot, &r);
            PopplerColor *c = poppler_annot_get_color(annot);
            char *contents = poppler_annot_get_contents(annot);
            if (out->len > 1) g_string_append_c(out, ',');
            g_string_append_printf(out, "{\"kind\":\"note\",\"color\":\"%02x%02x%02x\",\"boxes\":[", c ? c->red >> 8 : 255, c ? c->green >> 8 : 213, c ? c->blue >> 8 : 74);
            put_box(out, r.x1, height - r.y2, r.x2, height - r.y1);
            g_string_append(out, "],\"text\":");
            put_string(out, contents);
            g_string_append_c(out, '}');
            g_free(contents);
            g_free(c);
            continue;
        }
        if (!kind_of(annot)) continue;
        if (out->len > 1) g_string_append_c(out, ',');
        put_mark(out, annot, height);
    }
    poppler_page_free_annot_mapping(all);
    g_string_append_c(out, ']');
    finish(out);
}

static void ask_unmark(PopplerPage *page, double x, double y) {
    double width, height;
    poppler_page_get_size(page, &width, &height);
    GList *all = poppler_page_get_annot_mapping(page);
    GString *removed = NULL;
    /* The last one lies on top. */
    for (GList *at = g_list_last(all); at && !removed; at = at->prev) {
        PopplerAnnot *annot = ((PopplerAnnotMapping *)at->data)->annot;
        if (poppler_annot_get_annot_type(annot) == POPPLER_ANNOT_TEXT) {
            PopplerRectangle r;
            poppler_annot_get_rectangle(annot, &r);
            if (x < r.x1 || x > r.x2 || height - y < r.y1 || height - y > r.y2) continue;
            PopplerColor *c = poppler_annot_get_color(annot);
            char *contents = poppler_annot_get_contents(annot);
            removed = g_string_new("");
            g_string_append_printf(removed, "{\"kind\":\"note\",\"color\":\"%02x%02x%02x\",\"boxes\":[", c ? c->red >> 8 : 255, c ? c->green >> 8 : 213, c ? c->blue >> 8 : 74);
            put_box(removed, r.x1, height - r.y2, r.x2, height - r.y1);
            g_string_append(removed, "],\"text\":");
            put_string(removed, contents);
            g_string_append_c(removed, '}');
            g_free(contents);
            g_free(c);
            poppler_page_remove_annot(page, annot);
            continue;
        }
        if (!kind_of(annot)) continue;
        /* The whole mark may span lines of which only some have this place. */
        GArray *quads = poppler_annot_text_markup_get_quadrilaterals(POPPLER_ANNOT_TEXT_MARKUP(annot));
        for (guint i = 0; quads && i < quads->len && !removed; i++) {
            PopplerQuadrilateral q = g_array_index(quads, PopplerQuadrilateral, i);
            double left = MIN(MIN(q.p1.x, q.p2.x), MIN(q.p3.x, q.p4.x)), right = MAX(MAX(q.p1.x, q.p2.x), MAX(q.p3.x, q.p4.x));
            double low = MIN(MIN(q.p1.y, q.p2.y), MIN(q.p3.y, q.p4.y)), high = MAX(MAX(q.p1.y, q.p2.y), MAX(q.p3.y, q.p4.y));
            if (x < left || x > right || height - y < low || height - y > high) continue;
            removed = g_string_new("");
            put_mark(removed, annot, height);
            poppler_page_remove_annot(page, annot);
        }
        if (quads) g_array_free(quads, TRUE);
    }
    poppler_page_free_annot_mapping(all);
    if (removed) finish(removed); else fail("nothing");
}

static void ask_save(void) {
    GError *error = NULL;
    int fd = memfd_create("saved", MFD_CLOEXEC);
    struct stat info;
    bool done = fd >= 0 && poppler_document_save_to_fd(document, dup(fd), TRUE, &error);
    /* It leaves the end of the document in a buffer of its own. */
    if (fflush(NULL)) done = false;
    if (!done || fstat(fd, &info) || info.st_size == 0) {
        fail(error ? error->message : "memory");
        g_clear_error(&error);
    } else {
        void *data = mmap(NULL, (size_t)info.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
        if (data == MAP_FAILED) fail("memory");
        else { answer("ok", data, (size_t)info.st_size); munmap(data, (size_t)info.st_size); }
    }
    if (fd >= 0) close(fd);
}

int main(int count, char **arguments) {
    if (count != 2) { fprintf(stderr, "usage: larkspur-pages FILE\n"); return 2; }
    /* Read all of it now: another app may write to the file while it is shown. */
    char *data = NULL;
    gsize size = 0;
    if (!g_file_get_contents(arguments[1], &data, &size, NULL)) { fail("unreadable"); return 1; }
    int file = memfd_create("document", MFD_CLOEXEC);
    for (gsize at = 0; at < size;) {
        ssize_t n = file < 0 ? -1 : write(file, data + at, size - at);
        if (n <= 0) { fail("memory"); return 1; }
        at += (gsize)n;
    }
    g_free(data);
    if (!lock_up(3ul << 30)) { fail("The document cannot be opened safely on this system."); return 1; }

    char *line = NULL;
    size_t room = 0;
    for (ssize_t length; (length = getline(&line, &room, stdin)) > 0;) {
        if (line[length - 1] == '\n') line[length - 1] = 0;
        char **words = g_strsplit(line, "\t", -1);
        guint n = g_strv_length(words);
        const char *what = words[0] ? words[0] : "";
        PopplerPage *page = n > 1 && strcmp(what, "open") ? page_at(words[1]) : NULL;
        if (!strcmp(what, "open")) ask_open(file, n > 1 ? words[1] : "");
        else if (!document) fail("closed");
        else if (!strcmp(what, "save")) ask_save();
        else if (!strcmp(what, "clean")) ask_clean();
        else if (!page) fail("page");
        else if (!strcmp(what, "render") && n == 8) ask_render(page, words + 2);
        else if (!strcmp(what, "text")) ask_text(page);
        else if (!strcmp(what, "links")) ask_links(page);
        else if (!strcmp(what, "marks")) ask_marks(page);
        else if (!strcmp(what, "mark") && n == 5) ask_mark(page, words[2], words[3], words[4]);
        else if (!strcmp(what, "stamp") && n == 9) ask_stamp(page, words + 2);
        else if (!strcmp(what, "note") && (n == 6 || n == 7)) ask_note(page, words[2], words[3], words[4], words[5], n == 7 && !strcmp(words[6], "keep"));
        else if (!strcmp(what, "unmark") && n == 4) ask_unmark(page, g_ascii_strtod(words[2], NULL), g_ascii_strtod(words[3], NULL));
        else fail("question");
        g_clear_object(&page);
        g_strfreev(words);
    }
    return 0;
}
