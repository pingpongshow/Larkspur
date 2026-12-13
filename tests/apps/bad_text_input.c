// A hostile app: opens a window and, once it has the keyboard, sends the input
// method values that the protocol does not define. The window server must shrug
// it off. Prints "sent" when done. The build command is in hostile_test.py.
#include <stdio.h>
#include <string.h>
#include "cwayland.h"

static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct wl_seat *seat;
static struct xdg_wm_base *shell;
static struct zwp_text_input_manager_v3 *manager;
static int configured, entered;

static void added(void *d, struct wl_registry *r, uint32_t name, const char *kind, uint32_t v) {
#define BIND(var, type) if (!strcmp(kind, #type)) var = wl_registry_bind(r, name, &type##_interface, 1)
    BIND(compositor, wl_compositor); BIND(shm, wl_shm); BIND(seat, wl_seat);
    BIND(shell, xdg_wm_base); BIND(manager, zwp_text_input_manager_v3);
}
static void removed(void *d, struct wl_registry *r, uint32_t name) {}
static const struct wl_registry_listener registry = {added, removed};

static void configure(void *d, struct xdg_surface *s, uint32_t serial) {
    xdg_surface_ack_configure(s, serial);
    configured = 1;
}
static const struct xdg_surface_listener surface_events = {configure};

static void enter(void *d, struct zwp_text_input_v3 *t, struct wl_surface *s) { entered = 1; }
static void leave(void *d, struct zwp_text_input_v3 *t, struct wl_surface *s) {}
static void preedit(void *d, struct zwp_text_input_v3 *t, const char *s, int32_t a, int32_t b) {}
static void string(void *d, struct zwp_text_input_v3 *t, const char *s) {}
static void del(void *d, struct zwp_text_input_v3 *t, uint32_t a, uint32_t b) {}
static void done(void *d, struct zwp_text_input_v3 *t, uint32_t serial) {}
static const struct zwp_text_input_v3_listener text_events = {enter, leave, preedit, string, del, done};

int main(void) {
    struct wl_display *display = wl_display_connect(NULL);
    if (!display) return 1;
    wl_registry_add_listener(wl_display_get_registry(display), &registry, NULL);
    wl_display_roundtrip(display);
    if (!compositor || !shm || !seat || !shell || !manager) return 2;

    struct zwp_text_input_v3 *text = zwp_text_input_manager_v3_get_text_input(manager, seat);
    zwp_text_input_v3_add_listener(text, &text_events, NULL);
    struct wl_surface *surface = wl_compositor_create_surface(compositor);
    struct xdg_surface *role = xdg_wm_base_get_xdg_surface(shell, surface);
    xdg_surface_add_listener(role, &surface_events, NULL);
    xdg_toplevel_set_title(xdg_surface_get_toplevel(role), "Hostile");
    wl_surface_commit(surface);
    while (!configured) if (wl_display_dispatch(display) < 0) return 3;

    int size = 300 * 200 * 4;
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, cwl_shared_memory(size), size);
    wl_surface_attach(surface, wl_shm_pool_create_buffer(pool, 0, 300, 200, 1200, WL_SHM_FORMAT_XRGB8888), 0, 0);
    wl_surface_damage(surface, 0, 0, 300, 200);
    wl_surface_commit(surface);
    while (!entered) if (wl_display_dispatch(display) < 0) return 4;

    const uint32_t bad[] = {0xFFFFFFFF, 0x80000000, 1000, 15};
    for (int i = 0; i < 4; i++) {
        zwp_text_input_v3_enable(text);
        zwp_text_input_v3_set_surrounding_text(text, "text", -5, 900);
        zwp_text_input_v3_set_text_change_cause(text, bad[i]);
        zwp_text_input_v3_set_content_type(text, bad[i], bad[i]);
        zwp_text_input_v3_set_cursor_rectangle(text, -2147483647, 5, -10, 2147483647);
        zwp_text_input_v3_commit(text);
        if (wl_display_roundtrip(display) < 0) return 5;
    }
    puts("sent");
    return 0;
}
