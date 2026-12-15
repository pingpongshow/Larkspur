/* What the browser needs of WebKit, without its types. All of it is for the main thread. */
#pragma once
#include <poll.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* ---- The loop of GLib, inside of ours ---- */

/* Fills in the files to wait for and returns how many there are. */
int cw_loop_prepare(struct pollfd *files, int most, int *wait);
void cw_loop_run(struct pollfd *files, int count);

/* ---- Screen and clipboard ---- */

typedef struct {
    const char *type;
    const uint8_t *data;
    size_t size;
} cw_piece;
typedef struct {
    /* The graphics chip, and what pictures on it may look like. NULL and 0 without one. */
    const char *device;
    const uint32_t *formats;
    const uint64_t *modifiers;
    int32_t format_count;
    /* Reads the clipboard into memory from malloc. */
    bool (*read)(const char *type, uint8_t **data, size_t *size);
    void (*write)(const cw_piece *, size_t count);
} cw_setup;
void cw_start(const cw_setup *);
/* `rate` in thousandths of a picture in a second. */
void cw_set_screen(int width, int height, double scale, int rate);
/* Somebody else copied something. `types` ends with NULL. */
void cw_clipboard_changed(const char *const *types);

/* ---- What is kept between visits ---- */

typedef struct cw_session cw_session;
typedef struct cw_download cw_download;
typedef enum { CW_DOWNLOAD_STARTS, CW_DOWNLOAD_GROWS, CW_DOWNLOAD_ENDS, CW_DOWNLOAD_FAILS } cw_download_news;
typedef struct {
    void *context;
    /* At the start `name` is what it may be called; say where to with cw_download_to. */
    void (*download)(void *, cw_download *, cw_download_news, const char *name);
} cw_session_events;
/* Without folders nothing is kept, as in a private window. */
cw_session *cw_session_create(const char *data, const char *cache, cw_session_events);
void cw_session_destroy(cw_session *);
void cw_session_download(cw_session *, const char *address);
void cw_download_to(cw_download *, const char *path);
void cw_download_cancel(cw_download *);
double cw_download_progress(cw_download *);
uint64_t cw_download_size(cw_download *);
const char *cw_download_address(cw_download *);
/* Who was kept from following the user, and on how many sites. Ends with a NULL. */
void cw_session_followers(cw_session *, void *context, void (*)(void *, const char *domain, int sites));
/* Everything since so many seconds ago, or all of it. */
void cw_session_forget(cw_session *, double seconds, bool cookies, bool cache, void *context, void (*)(void *));

/* Rules for what is not to be loaded, in WebKit's own form. They are compiled once, into `folder`. */
typedef struct cw_rules cw_rules;
void cw_rules_load(const char *folder, const char *name, const char *json, void *context, void (*)(void *, cw_rules *));

/* ---- Extensions ---- */

/* Addresses of a scheme of our own, such as that of extensions. What a page asks for
   there, `serve` answers with cw_request_finish or cw_request_fail; `from` is the page
   that asks, if it is one of ours. Before any page is made. */
typedef struct cw_request cw_request;
typedef struct cw_page cw_page;
void cw_scheme_register(const char *scheme, void *context, void (*serve)(void *, cw_request *, const char *address, cw_page *from));
/* `policy` is the Content-Security-Policy, if any; `shared` lets pages of other origins read it. */
void cw_request_finish(cw_request *, const uint8_t *data, size_t size, const char *type, const char *policy, bool shared);
void cw_request_fail(cw_request *, const char *reason);

/* A message from a script of a page that waits for its answer: JSON, or an error. Each is answered once. */
typedef struct cw_reply cw_reply;
void cw_reply_send(cw_reply *, const char *json, const char *error);
/* The page laid out on paper of this size, in points, as a PDF document; or why not. */
bool cw_can_print(void);
void cw_page_print_pdf(cw_page *, double width, double height, double top, double right, double bottom, double left, double scale,
                       void *context, void (*then)(void *, const uint8_t *pdf, size_t size, const char *error));
/* SHA-256, as 64 hexadecimal digits and a 0. */
void cw_sha256(const uint8_t *data, size_t size, char out[65]);

/* ---- Pages ---- */

/* A question that waits for its answer. Each is answered once. */
typedef struct cw_question cw_question;

typedef struct {
    int32_t fd;
    uint32_t offset, pitch;
} cw_plane;
typedef struct {
    /* The same for each picture that is drawn into the same place. */
    void *buffer;
    int32_t width, height;
    uint32_t format;
    uint64_t modifier;
    int32_t plane_count;
    cw_plane planes[4];
    /* Or in memory. */
    const uint8_t *pixels;
    size_t stride;
    /* It is finished when this can be read; -1 if it is already. Whoever gets it closes it. */
    int32_t fence;
    /* What has changed, in pixels. Nothing means all of it. */
    const int32_t (*damage)[4];
    int32_t damage_count;
} cw_picture;

typedef enum { CW_TITLE, CW_ADDRESS, CW_PROGRESS, CW_LOADING, CW_SOUND, CW_COLOR, CW_ICON, CW_CAPTURE, CW_TARGET } cw_news;
typedef enum { CW_LOAD_STARTS, CW_LOAD_MOVES, CW_LOAD_SHOWS, CW_LOAD_ENDS } cw_load;
typedef enum { CW_ALERT, CW_CONFIRM, CW_PROMPT, CW_LEAVE } cw_dialog;
typedef enum { CW_PLACE, CW_CAMERA, CW_MICROPHONE, CW_CAMERA_AND_MICROPHONE, CW_SCREEN, CW_NOTIFICATIONS, CW_POINTER, CW_DEVICES, CW_COOKIES, CW_OTHER } cw_permission;
typedef enum { CW_USE, CW_IGNORE, CW_DOWNLOAD } cw_decision;
typedef struct {
    const char *address, *type;
    /* 0 none, 1 left, 2 middle, 3 right. */
    int32_t button;
    uint32_t modifiers;
    bool is_new_window, is_by_user, is_file, can_show;
} cw_visit;
typedef struct {
    double x, y;
    const char *link, *link_text, *image, *media;
    bool has_selection, is_editable;
} cw_spot;
typedef struct {
    const char *title;
    bool is_group, is_enabled, is_chosen;
} cw_option;

typedef struct {
    void *context;
    void (*picture)(void *, const cw_picture *);
    /* It will not come again. */
    void (*buffer_gone)(void *buffer);
    void (*news)(void *, cw_news);
    void (*load)(void *, cw_load);
    /* True if a page of ours is shown instead. `certificate` is there if that was the reason. */
    bool (*failed)(void *, const char *address, const char *reason, int code, void *certificate);
    void (*cursor)(void *, const char *name);
    cw_decision (*visit)(void *, const cw_visit *);
    /* A page wants a window of its own. Make one with cw_page_create_for, or return NULL. */
    cw_page *(*opens)(void *, const cw_visit *);
    /* Now it knows how large it wants to be, or 0. */
    void (*ready)(void *, int width, int height, bool is_plain);
    void (*closes)(void *);
    void (*crashed)(void *, bool out_of_memory);
    void (*fullscreen)(void *, bool);
    void (*menu)(void *, const cw_spot *);
    void (*options)(void *, double x, double y, double width, double height, const cw_option *, int count, cw_question *);
    void (*dialog)(void *, cw_dialog, const char *text, const char *proposed, cw_question *);
    void (*permission)(void *, cw_permission, cw_question *);
    void (*files)(void *, bool many, const char *const *types, cw_question *);
    void (*credentials)(void *, const char *host, const char *realm, bool again, cw_question *);
    void (*notification)(void *, uint64_t number, const char *title, const char *text);
    /* The page takes one back. */
    void (*notification_gone)(void *, uint64_t number);
    void (*found)(void *, int count);
    void (*message)(void *, const char *name, const char *json);
    /* Typing begins or ends, or the place or the text around it has changed. */
    void (*typing)(void *);
} cw_page_events;

cw_page *cw_page_create(cw_session *, cw_page_events);
/* In the same processes, for a window that `page` opens. */
cw_page *cw_page_create_for(cw_page *page, cw_page_events);
void cw_page_destroy(cw_page *);

void cw_page_load(cw_page *, const char *address);
void cw_page_load_html(cw_page *, const char *html, const char *address);
void cw_page_reload(cw_page *, bool all);
void cw_page_stop(cw_page *);
void cw_page_move(cw_page *, int steps);
bool cw_page_can_move(cw_page *, int steps);
/* Pages before (or after) this one, the nearest first. */
void cw_page_list(cw_page *, bool after, void *context, void (*)(void *, const char *address, const char *title));
/* Good until the next call for the same page. */
const char *cw_page_title(cw_page *);
const char *cw_page_address(cw_page *);
/* Goes on with what was refused last, until the browser ends. */
void cw_page_trust(cw_page *, const char *host);
/* What is under the mouse, if it is a link. */
const char *cw_page_target(cw_page *);
double cw_page_progress(cw_page *);
bool cw_page_is_loading(cw_page *);
bool cw_page_makes_sound(cw_page *);
bool cw_page_is_muted(cw_page *);
void cw_page_mute(cw_page *, bool);
/* 0 not, 1 in use, 2 muted. */
int cw_page_camera(cw_page *);
int cw_page_microphone(cw_page *);
void cw_page_stop_capture(cw_page *);
/* Somebody pressed a notification, or it is gone. The page learns of it. */
void cw_page_notification_pressed(cw_page *, uint64_t number);
void cw_page_notification_closed(cw_page *, uint64_t number);
/* 0 not protected, 1 protected, 2 something is wrong with it. `issuer` from g_free's memory. */
int cw_page_protection(cw_page *, char **issuer);
bool cw_page_color(cw_page *, float rgba[4]);
/* Premultiplied BGRA pixels, good while the function runs. */
typedef void (*cw_pixels)(void *, const uint8_t *, int width, int height, size_t stride);
void cw_page_icon(cw_page *, void *context, cw_pixels);
void cw_page_snapshot(cw_page *, void *context, cw_pixels);
/* Everything needed to go on later, from malloc. */
uint8_t *cw_page_state(cw_page *, size_t *size);
bool cw_page_restore(cw_page *, const uint8_t *, size_t);

void cw_page_resize(cw_page *, int width, int height, double scale);
void cw_page_show(cw_page *, bool visible, bool active, bool focused);
void cw_page_drawn(cw_page *, void *buffer);
void cw_page_left_fullscreen(cw_page *);
/* 1 shift, 2 control, 4 option, 8 command; buttons from 256 on. */
typedef enum { CW_DOWN, CW_UP, CW_MOVE, CW_ENTER, CW_LEAVE_VIEW } cw_mouse;
void cw_page_mouse(cw_page *, cw_mouse, int button, double x, double y, uint32_t modifiers, int count, double time);
void cw_page_scroll(cw_page *, double x, double y, double dx, double dy, bool is_trackpad, bool ends, uint32_t modifiers, double time);
void cw_page_key(cw_page *, bool down, uint32_t code, uint32_t symbol, uint32_t modifiers, double time);

void cw_page_command(cw_page *, const char *name, const char *argument);
void cw_page_can(cw_page *, const char *command, void *context, void (*)(void *, bool));
void cw_page_zoom(cw_page *, double level);
double cw_page_get_zoom(cw_page *);
double cw_page_magnification(cw_page *);
/* Text NULL ends it. */
void cw_page_find(cw_page *, const char *text, bool backwards);
void cw_page_find_next(cw_page *, bool backwards);
void cw_page_save(cw_page *, const char *path, void *context, void (*)(void *, bool));
void cw_page_inspect(cw_page *);
/* Runs in a world of its own, which the page can't look into. The result is JSON or NULL. */
void cw_page_run(cw_page *, const char *script, void *context, void (*)(void *, const char *json));
/* At each page from now on. Messages come back with window.webkit.messageHandlers.NAME. */
void cw_page_add_script(cw_page *, const char *script, const char *message, bool at_start);
/* Within the page itself, before any script of its own. The page can see and change it. */
void cw_page_add_own_script(cw_page *p, const char *script);
void cw_page_add_style(cw_page *, const char *css);
void cw_page_add_rules(cw_page *, cw_rules *);
/* Only those of that name. */
void cw_page_remove_rules_named(cw_page *, const char *name);
/* Scripts and styles in a world of their own, as for an extension: only where the address
   matches a pattern of `allow` and none of `block` (NULL-ended; NULL for all). A NULL world is the page's own.
   They are kept by `group`, to take them away together. */
void cw_page_add_world_script(cw_page *, const char *group, const char *world, const char *script, const char *const *allow, const char *const *block, bool all_frames, bool at_start);
void cw_page_add_world_style(cw_page *, const char *group, const char *world, const char *css, const char *const *allow, const char *const *block, bool all_frames);
void cw_page_remove_group(cw_page *, const char *group);
/* Runs a script in `world` (NULL: the page's) and tells what it ended with, as JSON, or why it failed. */
void cw_page_evaluate(cw_page *, const char *world, const char *script, const char *source, void *context, void (*then)(void *, const char *json, const char *error));
/* Scripts of `world` (NULL: of the page itself) may send `name` messages that are answered. */
void cw_page_listen(cw_page *, const char *name, const char *world);
void cw_page_on_ask(cw_page *, void *context, void (*asks)(void *, const char *name, const char *json, cw_reply *));
/* Runs `body` as an async function in `world` with `argument` (JSON) as `value`, and tells what it returned, as JSON, or NULL. */
void cw_page_call(cw_page *, const char *world, const char *body, const char *argument, void *context, void (*then)(void *, const char *json));
void cw_page_remove_rules(cw_page *);
void cw_page_set_agent(cw_page *, const char *agent);
void cw_page_set_javascript(cw_page *, bool);

/* How the user wants things to look, which pages may follow. */
void cw_set_looks(bool dark, bool reduced_motion);
/* Whether a key with this symbol types this character. */
bool cw_symbol_is(uint32_t symbol, uint32_t character);

/* ---- Typing ---- */

typedef struct {
    bool is_typing, is_secret;
    double x, y, width, height;
    /* Offsets in bytes. */
    const char *text;
    uint32_t caret, anchor;
} cw_typing;
cw_typing cw_page_typing(cw_page *);
void cw_page_type(cw_page *, const char *text);
/* NULL ends it. `caret` in characters. */
void cw_page_mark(cw_page *, const char *text, int caret);
void cw_page_delete_around(cw_page *, int characters_before, int characters_after);

/* ---- Answers ---- */

void cw_answer(cw_question *, bool yes, const char *text);
/* Also NULL and 0. */
void cw_answer_files(cw_question *, const char *const *paths, int count);
/* -1 for none. */
void cw_answer_option(cw_question *, int index);
void cw_answer_credentials(cw_question *, const char *user, const char *password);
