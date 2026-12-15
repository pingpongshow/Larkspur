// test-input: a pointer and a keyboard for tests in a Wayland session that has neither
// (sway with no screen). Both last as long as it runs, so apps keep the pointer and the
// keyboard between commands as they would with real ones; a tool that makes a new device
// for each action (wtype, wlrctl) has the seat change under the app each time, and the
// first key or click after that change can be lost.
//
// Commands, one to a line on standard input; each is answered "ok" once the server has it:
//   move X Y             the pointer to a point of the screen (layout pixels)
//   down [B] / up [B] / click [B]     B is left (the default), right or middle
//   scroll DY            wheel steps, positive down
//   drag X Y             button down where the pointer is, move in steps to X Y, button up
//   type TEXT            the rest of the line, typed key by key (US layout)
//   key [MOD+...]NAME    one key by its XKB name, with modifiers ctrl, shift, alt, super
//                        (super is the Command key for apps)
//
// Build with build.sh next to it.
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>
#include <sys/mman.h>
#include <wayland-client.h>
#include <xkbcommon/xkbcommon.h>
#include "virtual-pointer.h"
#include "virtual-keyboard.h"

static struct wl_display *display;
static struct wl_seat *seat;
static struct zwlr_virtual_pointer_manager_v1 *pointers;
static struct zwp_virtual_keyboard_manager_v1 *keyboards;
static struct zwlr_virtual_pointer_v1 *pointer;
static struct zwp_virtual_keyboard_v1 *keyboard;
static struct xkb_keymap *keymap;
static unsigned width = 1280, height = 800;
static double px, py;
static uint32_t shift, ctrl, alt, super;

static void global(void *data, struct wl_registry *r, uint32_t name, const char *iface, uint32_t version) {
    if (!strcmp(iface, wl_seat_interface.name) && !seat) seat = wl_registry_bind(r, name, &wl_seat_interface, 1);
    else if (!strcmp(iface, zwlr_virtual_pointer_manager_v1_interface.name))
        pointers = wl_registry_bind(r, name, &zwlr_virtual_pointer_manager_v1_interface, 1);
    else if (!strcmp(iface, zwp_virtual_keyboard_manager_v1_interface.name))
        keyboards = wl_registry_bind(r, name, &zwp_virtual_keyboard_manager_v1_interface, 1);
}
static void global_remove(void *data, struct wl_registry *r, uint32_t name) {}
static const struct wl_registry_listener registry = { global, global_remove };

static uint32_t now(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint32_t)(t.tv_sec * 1000 + t.tv_nsec / 1000000);
}
static void pause_ms(int ms) { wl_display_roundtrip(display); usleep(ms * 1000); }

// The pointer.
static void move_to(double x, double y) {
    px = x; py = y;
    zwlr_virtual_pointer_v1_motion_absolute(pointer, now(), (uint32_t)x, (uint32_t)y, width, height);
    zwlr_virtual_pointer_v1_frame(pointer);
}
static uint32_t button(const char *name) {
    if (name && !strcmp(name, "right")) return 0x111;
    if (name && !strcmp(name, "middle")) return 0x112;
    return 0x110;
}
static void press(uint32_t b, int down) {
    zwlr_virtual_pointer_v1_button(pointer, now(), b, down ? 1 : 0);
    zwlr_virtual_pointer_v1_frame(pointer);
}

// The keyboard: the default XKB keymap (us), and keys found in it by what they type.
static int setup_keyboard(void) {
    struct xkb_context *context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    struct xkb_rule_names names = { .layout = "us" };
    keymap = xkb_keymap_new_from_names(context, &names, XKB_KEYMAP_COMPILE_NO_FLAGS);
    if (!keymap) return 0;
    char *text = xkb_keymap_get_as_string(keymap, XKB_KEYMAP_FORMAT_TEXT_V1);
    size_t size = strlen(text) + 1;
    int fd = memfd_create("test-input-keymap", MFD_CLOEXEC);
    if (fd < 0 || write(fd, text, size) != (ssize_t)size) return 0;
    free(text);
    keyboard = zwp_virtual_keyboard_manager_v1_create_virtual_keyboard(keyboards, seat);
    zwp_virtual_keyboard_v1_keymap(keyboard, WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1, fd, (uint32_t)size);
    close(fd);
    shift = 1u << xkb_keymap_mod_get_index(keymap, XKB_MOD_NAME_SHIFT);
    ctrl = 1u << xkb_keymap_mod_get_index(keymap, XKB_MOD_NAME_CTRL);
    alt = 1u << xkb_keymap_mod_get_index(keymap, XKB_MOD_NAME_ALT);
    super = 1u << xkb_keymap_mod_get_index(keymap, XKB_MOD_NAME_LOGO);
    return 1;
}
/// The key (an XKB key code) that gives the symbol, at the first or the shifted level.
static int find_key(xkb_keysym_t sym, xkb_keycode_t *code, int *shifted) {
    for (int level = 0; level < 2; level++)
        for (xkb_keycode_t k = xkb_keymap_min_keycode(keymap); k <= xkb_keymap_max_keycode(keymap); k++) {
            const xkb_keysym_t *syms;
            if (xkb_keymap_key_get_syms_by_level(keymap, k, 0, level, &syms) == 1 && syms[0] == sym) {
                *code = k; *shifted = level; return 1;
            }
        }
    return 0;
}
static void hit(xkb_keycode_t code, uint32_t mods) {
    zwp_virtual_keyboard_v1_modifiers(keyboard, mods, 0, 0, 0);
    zwp_virtual_keyboard_v1_key(keyboard, now(), code - 8, WL_KEYBOARD_KEY_STATE_PRESSED);
    pause_ms(15);
    zwp_virtual_keyboard_v1_key(keyboard, now(), code - 8, WL_KEYBOARD_KEY_STATE_RELEASED);
    if (mods) zwp_virtual_keyboard_v1_modifiers(keyboard, 0, 0, 0, 0);
    pause_ms(15);
}
static int type_char(uint32_t c) {
    xkb_keysym_t sym = c == '\n' ? XKB_KEY_Return : c == '\t' ? XKB_KEY_Tab : xkb_utf32_to_keysym(c);
    xkb_keycode_t code; int shifted;
    if (!find_key(sym, &code, &shifted)) return 0;
    hit(code, shifted ? shift : 0);
    return 1;
}
/// Decodes UTF-8 and types it; characters the layout has no key for are left out.
static void type_text(const char *s) {
    while (*s) {
        unsigned char b = (unsigned char)*s; uint32_t c; int n;
        if (b < 0x80) { c = b; n = 1; } else if ((b & 0xe0) == 0xc0) { c = b & 0x1f; n = 2; }
        else if ((b & 0xf0) == 0xe0) { c = b & 0x0f; n = 3; } else { c = b & 0x07; n = 4; }
        for (int i = 1; i < n && s[i]; i++) c = (c << 6) | (s[i] & 0x3f);
        s += n;
        if (!type_char(c)) fprintf(stderr, "test-input: no key types U+%04X\n", c);
    }
}
static int key_combo(char *spec) {
    uint32_t mods = 0; char *name = spec, *plus;
    while ((plus = strchr(name, '+')) && plus[1]) {
        *plus = 0;
        if (!strcasecmp(name, "ctrl") || !strcasecmp(name, "control")) mods |= ctrl;
        else if (!strcasecmp(name, "shift")) mods |= shift;
        else if (!strcasecmp(name, "alt") || !strcasecmp(name, "option")) mods |= alt;
        else if (!strcasecmp(name, "super") || !strcasecmp(name, "cmd") || !strcasecmp(name, "command")) mods |= super;
        else return 0;
        name = plus + 1;
    }
    xkb_keysym_t sym = xkb_keysym_from_name(name, XKB_KEYSYM_NO_FLAGS);
    if (sym == XKB_KEY_NoSymbol) sym = xkb_keysym_from_name(name, XKB_KEYSYM_CASE_INSENSITIVE);
    xkb_keycode_t code; int shifted;
    if (sym == XKB_KEY_NoSymbol || !find_key(sym, &code, &shifted)) return 0;
    hit(code, mods | (shifted ? shift : 0));
    return 1;
}

int main(int argc, char **argv) {
    if (argc > 2) { width = atoi(argv[1]); height = atoi(argv[2]); }
    display = wl_display_connect(NULL);
    if (!display) { fprintf(stderr, "test-input: no Wayland display\n"); return 1; }
    wl_registry_add_listener(wl_display_get_registry(display), &registry, NULL);
    wl_display_roundtrip(display);
    if (!seat || !pointers || !keyboards) { fprintf(stderr, "test-input: the server offers no virtual pointer or keyboard\n"); return 1; }
    pointer = zwlr_virtual_pointer_manager_v1_create_virtual_pointer(pointers, seat);
    if (!setup_keyboard()) { fprintf(stderr, "test-input: no keymap\n"); return 1; }
    wl_display_roundtrip(display);
    setvbuf(stdout, NULL, _IOLBF, 0);
    printf("ready\n");
    char line[4096];
    while (fgets(line, sizeof line, stdin)) {
        line[strcspn(line, "\n")] = 0;
        char *rest = strchr(line, ' ');
        if (rest) *rest++ = 0; else rest = "";
        char *cmd = line, *a = strtok(rest[0] && strcmp(cmd, "type") ? rest : NULL, " "), *b = a ? strtok(NULL, " ") : NULL;
        int ok = 1;
        if (!strcmp(cmd, "move") && a && b) move_to(atof(a), atof(b));
        else if (!strcmp(cmd, "down")) press(button(a), 1);
        else if (!strcmp(cmd, "up")) press(button(a), 0);
        else if (!strcmp(cmd, "click")) { press(button(a), 1); pause_ms(30); press(button(a), 0); }
        else if (!strcmp(cmd, "scroll") && a) {
            int steps = atoi(a);
            zwlr_virtual_pointer_v1_axis_source(pointer, 0);
            zwlr_virtual_pointer_v1_axis_discrete(pointer, now(), 0, wl_fixed_from_int(15 * steps), steps);
            zwlr_virtual_pointer_v1_frame(pointer);
        } else if (!strcmp(cmd, "drag") && a && b) {
            double x0 = px, y0 = py, x1 = atof(a), y1 = atof(b);
            press(0x110, 1); pause_ms(30);
            for (int i = 1; i <= 20; i++) { move_to(x0 + (x1 - x0) * i / 20, y0 + (y1 - y0) * i / 20); pause_ms(15); }
            press(0x110, 0);
        } else if (!strcmp(cmd, "type")) type_text(rest);
        else if (!strcmp(cmd, "key") && a) ok = key_combo(a);
        else ok = 0;
        wl_display_roundtrip(display);
        printf(ok ? "ok\n" : "unknown\n");
    }
    zwlr_virtual_pointer_v1_destroy(pointer);
    zwp_virtual_keyboard_v1_destroy(keyboard);
    wl_display_roundtrip(display);
    return 0;
}
