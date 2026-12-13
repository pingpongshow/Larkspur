/* Reads one picture for Preview, whatever its format. Like larkspur-pages it can
 * do nothing else, as pictures come from anywhere too.
 *
 *   larkspur-picture FILE WIDTH HEIGHT
 *
 * Writes a line and then pixels, as premultiplied BGRA:
 *
 *   ok WIDTH HEIGHT FULL-WIDTH FULL-HEIGHT KIND FRAMES [MILLISECONDS ...]
 *
 * It is made smaller to fit into WIDTH and HEIGHT; the full size is that of the
 * file. KIND is `pixels` or `drawing`, which has no size of its own. Pictures
 * that move have more than one frame; 0 at the end means that the last one stays.
 */
#define _GNU_SOURCE
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <larkspur_graphics.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lock.h"

enum { MOST_FRAMES = 600 };

/* Its length is a multiple of 64, so that the pixels after it lie well in memory. */
static void put_head(int width, int height, int full_width, int full_height, const char *kind, unsigned frames, const char *times) {
    char *head = g_strdup_printf("ok %d %d %d %d %s %u%s", width, height, full_width, full_height, kind, frames, times);
    printf("%s%*s\n", head, (int)(63 - strlen(head) % 64), "");
    g_free(head);
}
static int fail(const char *why) { printf("error %s\n", why); return 1; }

static void put_pixels(const uint8_t *from, size_t stride, int width, int height) {
    for (int y = 0; y < height; y++) fwrite(from + (size_t)y * stride, 4, (size_t)width, stdout);
}
/* The loader for TIFF has done this already. */
static bool is_premultiplied;

static void put_pixbuf(const GdkPixbuf *picture) {
    int width = gdk_pixbuf_get_width(picture), height = gdk_pixbuf_get_height(picture), n = gdk_pixbuf_get_n_channels(picture);
    const guchar *pixels = gdk_pixbuf_read_pixels(picture);
    size_t stride = (size_t)gdk_pixbuf_get_rowstride(picture);
    uint8_t *row = g_malloc((size_t)width * 4);
    for (int y = 0; y < height; y++) {
        const guchar *p = pixels + (size_t)y * stride;
        for (int x = 0; x < width; x++, p += n) {
            unsigned a = n == 4 ? p[3] : 255, by = is_premultiplied ? 255 : a;
            for (int c = 0; c < 3; c++) row[x * 4 + c] = (uint8_t)((p[2 - c] * by + 127) / 255);
            row[x * 4 + 3] = (uint8_t)a;
        }
        fwrite(row, 4, (size_t)width, stdout);
    }
    g_free(row);
}

static GdkPixbuf *fitted(GdkPixbuf *picture, int width, int height) {
    int w = gdk_pixbuf_get_width(picture), h = gdk_pixbuf_get_height(picture);
    double fit = MIN(1, MIN((double)width / w, (double)height / h));
    return fit < 1 ? gdk_pixbuf_scale_simple(picture, MAX(1, (int)(w * fit + 0.5)), MAX(1, (int)(h * fit + 0.5)), GDK_INTERP_BILINEAR) : g_object_ref(picture);
}

/* The formats that the drawing library does not know. */
static int read_other(const char *data, gsize size, int width, int height) {
    GdkPixbufLoader *loader = gdk_pixbuf_loader_new();
    bool fine = gdk_pixbuf_loader_write(loader, (const guchar *)data, size, NULL);
    /* The end may be missing; what there is can still be shown. */
    gdk_pixbuf_loader_close(loader, NULL);
    GdkPixbufAnimation *moving = gdk_pixbuf_loader_get_animation(loader);
    if (!moving || !gdk_pixbuf_animation_get_static_image(moving)) return fail(fine ? "unknown" : "damaged");
    if (gdk_pixbuf_animation_is_static_image(moving)) {
        GdkPixbuf *whole = gdk_pixbuf_apply_embedded_orientation(gdk_pixbuf_animation_get_static_image(moving)), *picture = fitted(whole, width, height);
        if (!picture) return fail("memory");
        put_head(gdk_pixbuf_get_width(picture), gdk_pixbuf_get_height(picture), gdk_pixbuf_get_width(whole), gdk_pixbuf_get_height(whole), "pixels", 1, "");
        put_pixbuf(picture);
        return 0;
    }
    /* A pretended clock goes from one frame to the next. */
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    GTimeVal now = {0, 0};
    GdkPixbufAnimationIter *at = gdk_pixbuf_animation_get_iter(moving, &now);
    GPtrArray *frames = g_ptr_array_new();
    GString *times = g_string_new("");
    int full_width = gdk_pixbuf_animation_get_width(moving), full_height = gdk_pixbuf_animation_get_height(moving);
    size_t pixels = 0;
    GdkPixbuf *first = NULL;
    while (frames->len < MOST_FRAMES && pixels < 80000000) {
        GdkPixbuf *frame = fitted(gdk_pixbuf_animation_iter_get_pixbuf(at), width, height);
        int wait = gdk_pixbuf_animation_iter_get_delay_time(at);
        if (!frame) break;
        if (!first) first = frame;
        if (gdk_pixbuf_get_width(frame) != gdk_pixbuf_get_width(first) || gdk_pixbuf_get_height(frame) != gdk_pixbuf_get_height(first)) break;
        GdkPixbuf *own = gdk_pixbuf_copy(frame); /* The next one may use the same memory. */
        if (!own) break;
        if (wait < 0 && frames->len > 0) {
            GdkPixbuf *last = g_ptr_array_index(frames, frames->len - 1);
            if (!memcmp(gdk_pixbuf_read_pixels(last), gdk_pixbuf_read_pixels(own), gdk_pixbuf_get_byte_length(own))) {
                g_string_truncate(times, (gsize)(strrchr(times->str, ' ') - times->str));
                g_string_append(times, " 0");
                break;
            }
        }
        g_ptr_array_add(frames, own);
        g_string_append_printf(times, " %d", wait < 0 ? 0 : wait);
        pixels += (size_t)gdk_pixbuf_get_width(own) * (size_t)gdk_pixbuf_get_height(own);
        /* A frame that stays for ever is the last; the first one again ends a round. */
        if (wait < 0) break;
        g_time_val_add(&now, wait * 1000l);
        if (!gdk_pixbuf_animation_iter_advance(at, &now)) break;
        if (frames->len > 1 && gdk_pixbuf_get_byte_length(own) == gdk_pixbuf_get_byte_length(g_ptr_array_index(frames, 0))) {
            GdkPixbuf *next = fitted(gdk_pixbuf_animation_iter_get_pixbuf(at), width, height);
            GdkPixbuf *begin = g_ptr_array_index(frames, 0), *second = g_ptr_array_index(frames, 1);
            static bool started;
            /* Two frames in a row as at the start: the round is over. */
            if (started && next && !memcmp(gdk_pixbuf_read_pixels(next), gdk_pixbuf_read_pixels(second), gdk_pixbuf_get_byte_length(second))) {
                g_ptr_array_remove_index(frames, frames->len - 1);
                char *last = strrchr(times->str, ' ');
                g_string_truncate(times, (gsize)(last - times->str));
                break;
            }
            started = next && !memcmp(gdk_pixbuf_read_pixels(next), gdk_pixbuf_read_pixels(begin), gdk_pixbuf_get_byte_length(begin));
            g_clear_object(&next);
        }
    }
    G_GNUC_END_IGNORE_DEPRECATIONS
    if (!first || frames->len == 0) return fail("damaged");
    put_head(gdk_pixbuf_get_width(first), gdk_pixbuf_get_height(first), full_width, full_height, "pixels", frames->len, times->str);
    for (guint i = 0; i < frames->len; i++) put_pixbuf(g_ptr_array_index(frames, i));
    return 0;
}

/* Icons hold the same picture in several sizes. The large ones are often PNG
 * files, which the loader does not know. */
static void find_in_icon(const char **data, gsize *size) {
    const uint8_t *d = (const uint8_t *)*data;
    if (*size < 22 || memcmp(d, "\0\0\1\0", 4)) return;
    int count = d[4] | d[5] << 8, best = 0;
    gsize best_at = 0, best_length = 0;
    for (int i = 0; i < count && 6 + (gsize)(i + 1) * 16 <= *size; i++) {
        const uint8_t *e = d + 6 + i * 16;
        int width = e[0] ? e[0] : 256;
        gsize length = e[8] | e[9] << 8 | e[10] << 16 | (gsize)e[11] << 24, at = e[12] | e[13] << 8 | e[14] << 16 | (gsize)e[15] << 24;
        if (width <= best || at > *size || length > *size - at || length < 8) continue;
        best = width;
        bool is_png = !memcmp(d + at, "\x89PNG\r\n\x1a\n", 8);
        best_at = is_png ? at : 0, best_length = is_png ? length : 0;
    }
    if (best_length) *data += best_at, *size = best_length;
}

int main(int count, char **arguments) {
    if (count != 4) { fprintf(stderr, "usage: larkspur-picture FILE WIDTH HEIGHT\n"); return 2; }
    int width = CLAMP(atoi(arguments[2]), 1, 32767), height = CLAMP(atoi(arguments[3]), 1, 32767);
    char *data = NULL;
    gsize size = 0;
    if (!g_file_get_contents(arguments[1], &data, &size, NULL)) return fail("unreadable");
    struct rlimit time = {60, 60};
    setrlimit(RLIMIT_CPU, &time);
    if (!lock_up(6ul << 30)) return fail("unsafe");

    const char *begin = data;
    find_in_icon(&begin, &size);
    is_premultiplied = size > 4 && (!memcmp(begin, "II*\0", 4) || !memcmp(begin, "MM\0*", 4));
    int full_width, full_height;
    bool is_drawing;
    if (!mg_image_measure(begin, size, &full_width, &full_height, &is_drawing)) return read_other(begin, size, width, height);
    if (is_drawing) {
        /* Drawn as large as there is room. */
        double fit = MIN((double)width / full_width, (double)height / full_height);
        width = MAX(1, (int)(full_width * fit + 0.5)), height = MAX(1, (int)(full_height * fit + 0.5));
    }
    mg_image *image = mg_image_read(begin, size, width, height);
    size_t stride;
    const void *pixels = image ? mg_image_pixels(image, &stride) : NULL;
    if (!pixels) return fail("damaged");
    mg_image_get_size(image, &width, &height);
    put_head(width, height, full_width, full_height, is_drawing ? "drawing" : "pixels", 1, "");
    put_pixels(pixels, stride, width, height);
    return fflush(stdout) ? 1 : 0;
}
