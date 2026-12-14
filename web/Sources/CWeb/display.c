/* A display, window, screen, clipboard and keyboard as WebKit knows them, made of what ours are. */
#include "shared.h"
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static cw_setup setup;
static char *device_name;
static WPEDisplay *display;
static WPEScreen *screen;
static WPEClipboard *clipboard;

/* ---- The loop ---- */

static int priority;
int cw_loop_prepare(struct pollfd *files, int most, int *wait) {
    GMainContext *context = g_main_context_default();
    if (!g_main_context_is_owner(context)) g_main_context_acquire(context);
    g_main_context_prepare(context, &priority);
    const int count = g_main_context_query(context, priority, wait, (GPollFD *)files, most);
    return MIN(count, most);
}
void cw_loop_run(struct pollfd *files, int count) {
    GMainContext *context = g_main_context_default();
    if (g_main_context_check(context, priority, (GPollFD *)files, count)) g_main_context_dispatch(context);
}

/* ---- Window ---- */

typedef struct { WPEToplevel parent; } CwWindow;
typedef struct { WPEToplevelClass parent; } CwWindowClass;
G_DEFINE_TYPE(CwWindow, cw_window, WPE_TYPE_TOPLEVEL)
/* A page asks for it. Only a new window follows, once, so no page can play with a window. */
static gboolean window_resize(WPEToplevel *w, int width, int height) {
    cw_page *page = g_object_get_data(G_OBJECT(w), "page");
    if (page) page->wanted_width = width, page->wanted_height = height;
    return FALSE;
}
static WPEScreen *window_screen(WPEToplevel *w) { (void)w; return screen; }
/* Who asks is the page; the signal of WebKit tells our window. */
static gboolean window_fullscreen(WPEToplevel *w, gboolean yes) {
    const WPEToplevelState now = wpe_toplevel_get_state(w);
    wpe_toplevel_state_changed(w, yes ? now | WPE_TOPLEVEL_STATE_FULLSCREEN : now & ~WPE_TOPLEVEL_STATE_FULLSCREEN);
    return TRUE;
}
static void cw_window_class_init(CwWindowClass *c) {
    WPEToplevelClass *t = WPE_TOPLEVEL_CLASS(c);
    t->resize = window_resize, t->get_screen = window_screen, t->set_fullscreen = window_fullscreen;
}
static void cw_window_init(CwWindow *w) { (void)w; }

/* ---- Screen ---- */

typedef struct { WPEScreen parent; } CwScreen;
typedef struct { WPEScreenClass parent; } CwScreenClass;
G_DEFINE_TYPE(CwScreen, cw_screen, WPE_TYPE_SCREEN)
static void cw_screen_class_init(CwScreenClass *c) { (void)c; }
static void cw_screen_init(CwScreen *s) { (void)s; }

void cw_set_screen(int width, int height, double scale, int rate) {
    wpe_screen_set_size(screen, width, height);
    wpe_screen_set_scale(screen, scale);
    wpe_screen_set_refresh_rate(screen, rate);
}

/* ---- Clipboard ---- */

typedef struct { WPEClipboard parent; } CwClipboard;
typedef struct { WPEClipboardClass parent; } CwClipboardClass;
G_DEFINE_TYPE(CwClipboard, cw_clipboard, WPE_TYPE_CLIPBOARD)
static GBytes *clipboard_read(WPEClipboard *c, const char *format) {
    (void)c;
    uint8_t *data = NULL;
    size_t size = 0;
    return setup.read && setup.read(format, &data, &size) ? g_bytes_new_with_free_func(data, size, free, data) : NULL;
}
static void clipboard_changed(WPEClipboard *c, GPtrArray *formats, gboolean is_local, WPEClipboardContent *content) {
    WPE_CLIPBOARD_CLASS(cw_clipboard_parent_class)->changed(c, formats, is_local, content);
    if (!is_local || !content || !setup.write) return;
    GArray *pieces = g_array_new(FALSE, FALSE, sizeof(cw_piece));
    GPtrArray *kept = g_ptr_array_new_with_free_func((GDestroyNotify)g_bytes_unref);
    const char *text = wpe_clipboard_content_get_text(content);
    if (text) { const cw_piece p = {"text/plain;charset=utf-8", (const uint8_t *)text, strlen(text)}; g_array_append_val(pieces, p); }
    for (guint i = 0; formats && i < formats->len; i++) {
        const char *type = g_ptr_array_index(formats, i);
        if (!type) break;
        if (text && g_str_has_prefix(type, "text/plain")) continue;
        GOutputStream *stream = g_memory_output_stream_new_resizable();
        if (wpe_clipboard_content_serialize(content, type, stream)) {
            g_output_stream_close(stream, NULL, NULL);
            GBytes *bytes = g_memory_output_stream_steal_as_bytes(G_MEMORY_OUTPUT_STREAM(stream));
            gsize size = 0;
            const void *data = g_bytes_get_data(bytes, &size);
            const cw_piece p = {type, data, size};
            g_array_append_val(pieces, p);
            g_ptr_array_add(kept, bytes);
        }
        g_object_unref(stream);
    }
    setup.write((const cw_piece *)(void *)pieces->data, pieces->len);
    g_array_unref(pieces);
    g_ptr_array_unref(kept);
}
static void cw_clipboard_class_init(CwClipboardClass *c) {
    WPEClipboardClass *k = WPE_CLIPBOARD_CLASS(c);
    k->read = clipboard_read, k->changed = clipboard_changed;
}
static void cw_clipboard_init(CwClipboard *c) { (void)c; }

void cw_clipboard_changed(const char *const *types) {
    GPtrArray *formats = g_ptr_array_new_with_free_func(g_free);
    for (; *types; types++) g_ptr_array_add(formats, g_strdup(*types));
    g_ptr_array_add(formats, NULL);
    WPE_CLIPBOARD_GET_CLASS(clipboard)->changed(clipboard, formats, FALSE, NULL);
    g_ptr_array_unref(formats);
}

/* ---- View ---- */

typedef struct { WPEView parent; cw_page *page; } CwView;
typedef struct { WPEViewClass parent; } CwViewClass;
G_DEFINE_TYPE(CwView, cw_view, WPE_TYPE_VIEW)
void cw_view_set_page(WPEView *v, cw_page *page) { ((CwView *)v)->page = page; }

/* The other side keeps something for each place pictures are drawn into. */
typedef struct { void *buffer; void (*gone)(void *); } Mark;
static void mark_gone(gpointer data) { Mark *m = data; m->gone(m->buffer); g_free(m); }

static gboolean view_render(WPEView *v, WPEBuffer *buffer, const WPERectangle *rects, guint count, GError **error) {
    cw_page *page = ((CwView *)v)->page;
    if (!page) { g_set_error_literal(error, WPE_VIEW_ERROR, WPE_VIEW_ERROR_RENDER_FAILED, "The page is closed"); return FALSE; }
    cw_picture p = {.buffer = buffer, .width = wpe_buffer_get_width(buffer), .height = wpe_buffer_get_height(buffer), .fence = -1, .damage_count = (int32_t)count};
    G_STATIC_ASSERT(sizeof(WPERectangle) == sizeof(int32_t[4]));
    p.damage = (const int32_t (*)[4])(const void *)rects;
    GBytes *bytes = NULL;
    if (WPE_IS_BUFFER_DMA_BUF(buffer)) {
        WPEBufferDMABuf *b = WPE_BUFFER_DMA_BUF(buffer);
        p.format = wpe_buffer_dma_buf_get_format(b), p.modifier = wpe_buffer_dma_buf_get_modifier(b);
        p.plane_count = (int32_t)MIN(wpe_buffer_dma_buf_get_n_planes(b), 4);
        for (int i = 0; i < p.plane_count; i++) p.planes[i] = (cw_plane){wpe_buffer_dma_buf_get_fd(b, (guint32)i), wpe_buffer_dma_buf_get_offset(b, (guint32)i), wpe_buffer_dma_buf_get_stride(b, (guint32)i)};
        p.fence = wpe_buffer_take_rendering_fence(buffer);
    } else if (WPE_IS_BUFFER_SHM(buffer)) {
        bytes = wpe_buffer_shm_get_data(WPE_BUFFER_SHM(buffer));
        p.pixels = g_bytes_get_data(bytes, NULL), p.stride = wpe_buffer_shm_get_stride(WPE_BUFFER_SHM(buffer));
    } else { g_set_error_literal(error, WPE_VIEW_ERROR, WPE_VIEW_ERROR_RENDER_FAILED, "An unknown kind of picture"); return FALSE; }
    if (!wpe_buffer_get_user_data(buffer)) {
        Mark *m = g_new(Mark, 1);
        *m = (Mark){buffer, page->tell.buffer_gone};
        wpe_buffer_set_user_data(buffer, m, mark_gone);
    }
    // The one before was never drawn.
    if (page->pending && page->pending != buffer) wpe_view_buffer_released(v, page->pending);
    g_set_object(&page->pending, buffer);
    page->tell.picture(page->tell.context, &p);
    return TRUE;
}
static void view_cursor(WPEView *v, const char *name) {
    cw_page *page = ((CwView *)v)->page;
    if (page) page->tell.cursor(page->tell.context, name);
}
static void cw_view_class_init(CwViewClass *c) {
    WPEViewClass *k = WPE_VIEW_CLASS(c);
    k->render_buffer = view_render, k->set_cursor_from_name = view_cursor;
}
static void cw_view_init(CwView *v) { (void)v; }

void cw_page_drawn(cw_page *page, void *buffer) {
    if (!page->pending || page->pending != buffer) return;
    WPEBuffer *old = page->shown;
    page->shown = page->pending, page->pending = NULL;
    wpe_view_buffer_rendered(page->view, page->shown);
    if (old && old != page->shown) wpe_view_buffer_released(page->view, old);
    g_clear_object(&old);
}

/* ---- Display ---- */

typedef struct { WPEDisplay parent; WPEDRMDevice *chip; WPEKeymap *keys; } CwDisplay;
typedef struct { WPEDisplayClass parent; } CwDisplayClass;
G_DEFINE_TYPE(CwDisplay, cw_display_object, WPE_TYPE_DISPLAY)
static gboolean display_connect(WPEDisplay *d, GError **e) { (void)d; (void)e; return TRUE; }
static WPEView *display_view(WPEDisplay *d) { return g_object_new(cw_view_get_type(), "display", d, NULL); }
static WPEToplevel *display_window(WPEDisplay *d, guint most) { return g_object_new(cw_window_get_type(), "display", d, "max-views", most, NULL); }
static gpointer display_egl(WPEDisplay *d, GError **e) {
    (void)d;
    g_set_error_literal(e, WPE_EGL_ERROR, WPE_EGL_ERROR_NOT_AVAILABLE, "It is not needed here");
    return NULL;
}
static WPEKeymap *display_keys(WPEDisplay *d) {
    CwDisplay *c = (CwDisplay *)d;
    if (!c->keys) c->keys = wpe_keymap_xkb_new();
    return c->keys;
}
static WPEClipboard *display_clipboard(WPEDisplay *d) {
    if (!clipboard) clipboard = g_object_new(cw_clipboard_get_type(), "display", d, NULL);
    return clipboard;
}
static WPEDRMDevice *display_chip(WPEDisplay *d) {
    CwDisplay *c = (CwDisplay *)d;
    if (!c->chip && device_name) c->chip = wpe_drm_device_new(device_name, device_name);
    return c->chip;
}
static WPEBufferFormats *display_formats(WPEDisplay *d) {
    WPEDRMDevice *chip = display_chip(d);
    if (!chip || !setup.format_count) return NULL;
    WPEBufferFormatsBuilder *b = wpe_buffer_formats_builder_new(chip);
    wpe_buffer_formats_builder_append_group(b, chip, WPE_BUFFER_FORMAT_USAGE_RENDERING);
    for (int i = 0; i < setup.format_count; i++) wpe_buffer_formats_builder_append_format(b, setup.formats[i], setup.modifiers[i]);
    return wpe_buffer_formats_builder_end(b);
}
static guint display_screens(WPEDisplay *d) { (void)d; return screen ? 1 : 0; }
static WPEScreen *display_screen(WPEDisplay *d, guint i) { (void)d; return i ? NULL : screen; }
static void cw_display_object_class_init(CwDisplayClass *c) {
    WPEDisplayClass *k = WPE_DISPLAY_CLASS(c);
    k->connect = display_connect, k->create_view = display_view, k->create_toplevel = display_window, k->get_egl_display = display_egl;
    k->get_keymap = display_keys, k->get_clipboard = display_clipboard, k->get_drm_device = display_chip, k->get_preferred_buffer_formats = display_formats;
    k->get_n_screens = display_screens, k->get_screen = display_screen;
}
static void cw_display_object_init(CwDisplay *d) { (void)d; }
WPEDisplay *cw_display(void) { return display; }

static void set(const char *name, GVariant *value) {
    GError *error = NULL;
    if (!wpe_settings_set_value(wpe_display_get_settings(display), name, value, WPE_SETTINGS_SOURCE_APPLICATION, &error)) {
        g_warning("%s: %s", name, error->message);
        g_error_free(error);
    }
}
void cw_set_looks(bool dark, bool reduced_motion) {
    if (!display) return;
    set(WPE_SETTING_DARK_MODE, g_variant_new_boolean(dark));
    set(WPE_SETTING_REDUCED_MOTION, g_variant_new_boolean(reduced_motion));
}

void cw_start(const cw_setup *given) {
    if (display) return;
    setup = *given;
    device_name = g_strdup(given->device);
    const size_t n = (size_t)given->format_count;
    setup.formats = g_memdup2(given->formats, n * sizeof *given->formats), setup.modifiers = g_memdup2(given->modifiers, n * sizeof *given->modifiers);
    display = g_object_new(cw_display_object_get_type(), NULL);
    screen = g_object_new(cw_screen_get_type(), "id", 1u, NULL);
    cw_set_screen(1920, 1080, 1, 60000);
    set(WPE_SETTING_FONT_NAME, g_variant_new_string("Inter 10"));
    set(WPE_SETTING_OVERLAY_SCROLLBARS, g_variant_new_boolean(TRUE));
    display_clipboard(display);
    wpe_display_connect(display, NULL);
    wpe_display_set_primary(display);
    wpe_display_screen_added(display, screen);
    wpe_display_set_available_input_devices(display, WPE_AVAILABLE_INPUT_DEVICE_MOUSE | WPE_AVAILABLE_INPUT_DEVICE_KEYBOARD);
}

/* ---- Typing ---- */

typedef struct { WebKitInputMethodContext parent; cw_page *page; char *marked; int caret; } CwMethod;
typedef struct { WebKitInputMethodContextClass parent; } CwMethodClass;
G_DEFINE_TYPE(CwMethod, cw_method, WEBKIT_TYPE_INPUT_METHOD_CONTEXT)
static void told(CwMethod *m) { if (m->page) m->page->tell.typing(m->page->tell.context); }
static void method_preedit(WebKitInputMethodContext *c, gchar **text, GList **lines, guint *caret) {
    CwMethod *m = (CwMethod *)c;
    const char *now = m->marked ? m->marked : "";
    if (text) *text = g_strdup(now);
    if (lines) *lines = *now ? g_list_prepend(NULL, webkit_input_method_underline_new(0, (guint)g_utf8_strlen(now, -1))) : NULL;
    if (caret) *caret = (guint)m->caret;
}
static gboolean method_filter(WebKitInputMethodContext *c, gpointer event) { (void)c; (void)event; return FALSE; }
static void method_in(WebKitInputMethodContext *c) {
    CwMethod *m = (CwMethod *)c;
    if (!m->page) return;
    m->page->typing.is_typing = true;
    m->page->typing.is_secret = webkit_input_method_context_get_input_purpose(c) == WEBKIT_INPUT_PURPOSE_PASSWORD;
    told(m);
}
static void method_out(WebKitInputMethodContext *c) {
    CwMethod *m = (CwMethod *)c;
    if (m->page) m->page->typing.is_typing = false, told(m);
}
static void method_area(WebKitInputMethodContext *c, int x, int y, int width, int height) {
    CwMethod *m = (CwMethod *)c;
    if (!m->page) return;
    cw_typing *t = &m->page->typing;
    t->x = x, t->y = y, t->width = width, t->height = height;
    told(m);
}
static void method_around(WebKitInputMethodContext *c, const gchar *text, guint length, guint caret, guint anchor) {
    CwMethod *m = (CwMethod *)c;
    if (!m->page) return;
    g_free(m->page->typed_around);
    m->page->typed_around = g_strndup(text, length);
    m->page->typing.text = m->page->typed_around, m->page->typing.caret = caret, m->page->typing.anchor = anchor;
    told(m);
}
static void method_reset(WebKitInputMethodContext *c) {
    CwMethod *m = (CwMethod *)c;
    if (!m->marked) return;
    g_clear_pointer(&m->marked, g_free);
    g_signal_emit_by_name(c, "preedit-finished");
}
static void method_finalize(GObject *o) { g_free(((CwMethod *)o)->marked); G_OBJECT_CLASS(cw_method_parent_class)->finalize(o); }
static void cw_method_class_init(CwMethodClass *k) {
    WebKitInputMethodContextClass *c = WEBKIT_INPUT_METHOD_CONTEXT_CLASS(k);
    c->get_preedit = method_preedit, c->filter_key_event = method_filter, c->notify_focus_in = method_in, c->notify_focus_out = method_out;
    c->notify_cursor_area = method_area, c->notify_surrounding = method_around, c->reset = method_reset;
    G_OBJECT_CLASS(k)->finalize = method_finalize;
}
static void cw_method_init(CwMethod *m) { (void)m; }
WebKitInputMethodContext *cw_method_new(cw_page *page) {
    CwMethod *m = g_object_new(cw_method_get_type(), NULL);
    m->page = page;
    return WEBKIT_INPUT_METHOD_CONTEXT(m);
}

cw_typing cw_page_typing(cw_page *p) { return p->typing; }
void cw_page_type(cw_page *p, const char *text) {
    cw_page_mark(p, NULL, 0);
    g_signal_emit_by_name(p->method, "committed", text);
}
void cw_page_mark(cw_page *p, const char *text, int caret) {
    CwMethod *m = (CwMethod *)p->method;
    const bool was = m->marked != NULL, is = text && *text;
    if (!was && !is) return;
    g_free(m->marked);
    m->marked = is ? g_strdup(text) : NULL, m->caret = caret;
    if (!was) g_signal_emit_by_name(m, "preedit-started");
    g_signal_emit_by_name(m, "preedit-changed");
    if (!is) g_signal_emit_by_name(m, "preedit-finished");
}
void cw_page_delete_around(cw_page *p, int before, int after) { g_signal_emit_by_name(p->method, "delete-surrounding", -before, (guint)(before + after)); }
void cw_method_leave(WebKitInputMethodContext *m) { ((CwMethod *)m)->page = NULL; }
bool cw_symbol_is(uint32_t symbol, uint32_t character) { return wpe_keyval_to_unicode(symbol) == character; }
