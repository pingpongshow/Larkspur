/* Pages, and what they ask and tell. */
#include "shared.h"
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>

#define TELL(page, what, ...) (page)->tell.what((page)->tell.context, ##__VA_ARGS__)

/* ---- Questions ---- */

typedef enum { ASK_DIALOG, ASK_PERMISSION, ASK_FILES, ASK_OPTION, ASK_CREDENTIALS } Asked;
struct cw_question { Asked kind; gpointer what; };
static cw_question *ask(Asked kind, gpointer what) { cw_question *q = g_new(cw_question, 1); *q = (cw_question){kind, what}; return q; }

static void finish(cw_question *q) {
    if (q->kind == ASK_DIALOG) webkit_script_dialog_unref(q->what); else g_object_unref(q->what);
    g_free(q);
}
void cw_answer(cw_question *q, bool yes, const char *text) {
    if (q->kind == ASK_DIALOG) {
        const WebKitScriptDialogType type = webkit_script_dialog_get_dialog_type(q->what);
        if (type == WEBKIT_SCRIPT_DIALOG_PROMPT) { if (yes) webkit_script_dialog_prompt_set_text(q->what, text ? text : ""); }
        else if (type != WEBKIT_SCRIPT_DIALOG_ALERT) webkit_script_dialog_confirm_set_confirmed(q->what, yes);
        webkit_script_dialog_close(q->what);
    } else if (q->kind == ASK_PERMISSION) { if (yes) webkit_permission_request_allow(q->what); else webkit_permission_request_deny(q->what); }
    finish(q);
}
void cw_answer_files(cw_question *q, const char *const *paths, int count) {
    if (count <= 0) webkit_file_chooser_request_cancel(q->what);
    else {
        GPtrArray *all = g_ptr_array_new();
        for (int i = 0; i < count; i++) g_ptr_array_add(all, (gpointer)paths[i]);
        g_ptr_array_add(all, NULL);
        webkit_file_chooser_request_select_files(q->what, (const gchar *const *)all->pdata);
        g_ptr_array_unref(all);
    }
    finish(q);
}
void cw_answer_option(cw_question *q, int index) {
    if (index >= 0) webkit_option_menu_activate_item(q->what, (guint)index); else webkit_option_menu_close(q->what);
    finish(q);
}
void cw_answer_credentials(cw_question *q, const char *user, const char *password) {
    if (user) {
        WebKitCredential *c = webkit_credential_new(user, password ? password : "", WEBKIT_CREDENTIAL_PERSISTENCE_FOR_SESSION);
        webkit_authentication_request_authenticate(q->what, c);
        webkit_credential_free(c);
    } else webkit_authentication_request_cancel(q->what);
    finish(q);
}

/* ---- What a page tells ---- */

static bool same_site(const char *a, const char *b) {
    GUri *x = a ? g_uri_parse(a, G_URI_FLAGS_NONE, NULL) : NULL, *y = b ? g_uri_parse(b, G_URI_FLAGS_NONE, NULL) : NULL;
    const bool same = x && y && !g_strcmp0(g_uri_get_scheme(x), g_uri_get_scheme(y)) && !g_strcmp0(g_uri_get_host(x), g_uri_get_host(y)) && g_uri_get_port(x) == g_uri_get_port(y);
    if (x) g_uri_unref(x);
    if (y) g_uri_unref(y);
    return same;
}
static void take_address(cw_page *p) { g_free(p->address); p->address = g_strdup(webkit_web_view_get_uri(p->web)); }
static void on_notify(GObject *web, GParamSpec *spec, cw_page *p) {
    (void)web;
    static const struct { const char *name; cw_news news; } all[] = {
        {"title", CW_TITLE}, {"uri", CW_ADDRESS}, {"estimated-load-progress", CW_PROGRESS}, {"is-loading", CW_LOADING}, {"is-playing-audio", CW_SOUND}, {"is-muted", CW_SOUND},
        {"theme-color", CW_COLOR}, {"page-icons", CW_ICON}, {"camera-capture-state", CW_CAPTURE}, {"microphone-capture-state", CW_CAPTURE}, {"display-capture-state", CW_CAPTURE}};
    // Pages change their own address without loading anything, but only within their site.
    if (!strcmp(spec->name, "uri") && same_site(p->address, webkit_web_view_get_uri(p->web))) take_address(p);
    for (size_t i = 0; i < G_N_ELEMENTS(all); i++) if (!strcmp(spec->name, all[i].name)) TELL(p, news, all[i].news);
}
static void on_load(WebKitWebView *web, WebKitLoadEvent event, cw_page *p) {
    (void)web;
    if (event == WEBKIT_LOAD_COMMITTED) take_address(p);
    TELL(p, load, event == WEBKIT_LOAD_STARTED ? CW_LOAD_STARTS : event == WEBKIT_LOAD_REDIRECTED ? CW_LOAD_MOVES : event == WEBKIT_LOAD_COMMITTED ? CW_LOAD_SHOWS : CW_LOAD_ENDS);
}
static gboolean on_failed(WebKitWebView *web, WebKitLoadEvent event, const gchar *address, GError *error, cw_page *p) {
    (void)web; (void)event;
    // The user stopped it, or it became a download or another app's business.
    if (g_error_matches(error, WEBKIT_NETWORK_ERROR, WEBKIT_NETWORK_ERROR_CANCELLED) || g_error_matches(error, WEBKIT_POLICY_ERROR, WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE)) return TRUE;
    const char *reason = error->domain == G_RESOLVER_ERROR ? "name" : g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CONNECTION_REFUSED) ? "refused" :
        g_error_matches(error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT) ? "slow" : g_error_matches(error, G_IO_ERROR, G_IO_ERROR_NETWORK_UNREACHABLE) || g_error_matches(error, G_IO_ERROR, G_IO_ERROR_HOST_UNREACHABLE) ? "offline" : error->message;
    return TELL(p, failed, address, reason, error->code, NULL);
}
static gboolean on_certificate(WebKitWebView *web, const gchar *address, GTlsCertificate *certificate, GTlsCertificateFlags errors, cw_page *p) {
    (void)web;
    g_set_object(&p->refused, certificate);
    return TELL(p, failed, address, errors & G_TLS_CERTIFICATE_EXPIRED ? "expired" : errors & G_TLS_CERTIFICATE_BAD_IDENTITY ? "identity" : errors & G_TLS_CERTIFICATE_UNKNOWN_CA ? "unknown" : "other", (int)errors, certificate);
}
static void read_visit(WebKitNavigationAction *a, cw_visit *v) {
    v->address = webkit_uri_request_get_uri(webkit_navigation_action_get_request(a));
    v->button = (int32_t)webkit_navigation_action_get_mouse_button(a);
    const guint m = webkit_navigation_action_get_modifiers(a);
    v->modifiers = (m & WPE_MODIFIER_KEYBOARD_SHIFT ? 1u : 0) | (m & (WPE_MODIFIER_KEYBOARD_CONTROL | WPE_MODIFIER_KEYBOARD_META) ? 8u : 0) | (m & WPE_MODIFIER_KEYBOARD_ALT ? 4u : 0);
    v->is_by_user = webkit_navigation_action_is_user_gesture(a);
}
static gboolean on_policy(WebKitWebView *web, WebKitPolicyDecision *decision, WebKitPolicyDecisionType type, cw_page *p) {
    (void)web;
    cw_visit v = {.can_show = true};
    if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
        WebKitResponsePolicyDecision *r = WEBKIT_RESPONSE_POLICY_DECISION(decision);
        WebKitURIResponse *answer = webkit_response_policy_decision_get_response(r);
        v.address = webkit_uri_response_get_uri(answer), v.type = webkit_uri_response_get_mime_type(answer), v.is_file = true;
        v.can_show = webkit_response_policy_decision_is_mime_type_supported(r);
        // "Save this" from the other side, even if it could be shown.
        SoupMessageHeaders *headers = webkit_uri_response_get_http_headers(answer);
        char *how = NULL;
        if (headers && soup_message_headers_get_content_disposition(headers, &how, NULL) && how && !g_ascii_strcasecmp(how, "attachment")) v.can_show = false;
        g_free(how);
    } else {
        read_visit(webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(decision)), &v);
        v.is_new_window = type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION;
    }
    switch (TELL(p, visit, &v)) {
    case CW_USE: webkit_policy_decision_use(decision); break;
    case CW_IGNORE: webkit_policy_decision_ignore(decision); break;
    case CW_DOWNLOAD: webkit_policy_decision_download(decision); break;
    }
    return TRUE;
}
static WebKitWebView *on_create(WebKitWebView *web, WebKitNavigationAction *action, cw_page *p) {
    (void)web;
    cw_visit v = {.is_new_window = true, .can_show = true};
    read_visit(action, &v);
    cw_page *new = TELL(p, opens, &v);
    return new ? new->web : NULL;
}
static void on_ready(WebKitWebView *web, cw_page *p) {
    TELL(p, ready, p->wanted_width, p->wanted_height, !webkit_window_properties_get_toolbar_visible(webkit_web_view_get_window_properties(web)));
}
static void on_close(WebKitWebView *web, cw_page *p) { (void)web; TELL(p, closes); }
static void on_crash(WebKitWebView *web, WebKitWebProcessTerminationReason why, cw_page *p) { (void)web; TELL(p, crashed, why == WEBKIT_WEB_PROCESS_EXCEEDED_MEMORY_LIMIT); }
static gboolean on_fullscreen(WebKitWebView *web, cw_page *p) { (void)web; p->is_fullscreen = true; TELL(p, fullscreen, true); return FALSE; }
static gboolean on_no_fullscreen(WebKitWebView *web, cw_page *p) { (void)web; p->is_fullscreen = false; TELL(p, fullscreen, false); return FALSE; }
static void on_target(WebKitWebView *web, WebKitHitTestResult *hit, guint modifiers, cw_page *p) {
    (void)web; (void)modifiers;
    const char *now = webkit_hit_test_result_context_is_link(hit) ? webkit_hit_test_result_get_link_uri(hit) : NULL;
    if (!g_strcmp0(now, p->target)) return;
    g_free(p->target);
    p->target = g_strdup(now);
    TELL(p, news, CW_TARGET);
}
static gboolean on_menu(WebKitWebView *web, WebKitContextMenu *menu, WebKitHitTestResult *hit, cw_page *p) {
    (void)web; (void)menu;
    const cw_spot s = {.x = p->press_x, .y = p->press_y, .link = webkit_hit_test_result_context_is_link(hit) ? webkit_hit_test_result_get_link_uri(hit) : NULL,
        .link_text = webkit_hit_test_result_context_is_link(hit) ? webkit_hit_test_result_get_link_label(hit) : NULL,
        .image = webkit_hit_test_result_context_is_image(hit) ? webkit_hit_test_result_get_image_uri(hit) : NULL,
        .media = webkit_hit_test_result_context_is_media(hit) ? webkit_hit_test_result_get_media_uri(hit) : NULL,
        .has_selection = webkit_hit_test_result_context_is_selection(hit), .is_editable = webkit_hit_test_result_context_is_editable(hit)};
    TELL(p, menu, &s);
    return TRUE;
}
static gboolean on_options(WebKitWebView *web, WebKitOptionMenu *menu, WebKitRectangle *r, cw_page *p) {
    (void)web;
    const guint n = webkit_option_menu_get_n_items(menu);
    cw_option *all = g_new0(cw_option, n + 1);
    for (guint i = 0; i < n; i++) {
        WebKitOptionMenuItem *item = webkit_option_menu_get_item(menu, i);
        all[i] = (cw_option){webkit_option_menu_item_get_label(item), webkit_option_menu_item_is_group_label(item), webkit_option_menu_item_is_enabled(item), webkit_option_menu_item_is_selected(item)};
    }
    TELL(p, options, r->x, r->y, r->width, r->height, all, (int)n, ask(ASK_OPTION, g_object_ref(menu)));
    g_free(all);
    return TRUE;
}
static gboolean on_dialog(WebKitWebView *web, WebKitScriptDialog *d, cw_page *p) {
    (void)web;
    const WebKitScriptDialogType type = webkit_script_dialog_get_dialog_type(d);
    TELL(p, dialog, type == WEBKIT_SCRIPT_DIALOG_ALERT ? CW_ALERT : type == WEBKIT_SCRIPT_DIALOG_CONFIRM ? CW_CONFIRM : type == WEBKIT_SCRIPT_DIALOG_PROMPT ? CW_PROMPT : CW_LEAVE,
         webkit_script_dialog_get_message(d), type == WEBKIT_SCRIPT_DIALOG_PROMPT ? webkit_script_dialog_prompt_get_default_text(d) : NULL, ask(ASK_DIALOG, webkit_script_dialog_ref(d)));
    return TRUE;
}
static gboolean on_permission(WebKitWebView *web, WebKitPermissionRequest *r, cw_page *p) {
    (void)web;
    cw_permission what = CW_OTHER;
    if (WEBKIT_IS_GEOLOCATION_PERMISSION_REQUEST(r)) what = CW_PLACE;
    else if (WEBKIT_IS_NOTIFICATION_PERMISSION_REQUEST(r)) what = CW_NOTIFICATIONS;
    else if (WEBKIT_IS_POINTER_LOCK_PERMISSION_REQUEST(r)) what = CW_POINTER;
    else if (WEBKIT_IS_DEVICE_INFO_PERMISSION_REQUEST(r)) what = CW_DEVICES;
    else if (WEBKIT_IS_WEBSITE_DATA_ACCESS_PERMISSION_REQUEST(r)) what = CW_COOKIES;
    else if (WEBKIT_IS_USER_MEDIA_PERMISSION_REQUEST(r)) {
        WebKitUserMediaPermissionRequest *m = WEBKIT_USER_MEDIA_PERMISSION_REQUEST(r);
        const bool sees = webkit_user_media_permission_is_for_video_device(m), hears = webkit_user_media_permission_is_for_audio_device(m);
        what = webkit_user_media_permission_is_for_display_device(m) ? CW_SCREEN : sees && hears ? CW_CAMERA_AND_MICROPHONE : sees ? CW_CAMERA : CW_MICROPHONE;
    }
    TELL(p, permission, what, ask(ASK_PERMISSION, g_object_ref(r)));
    return TRUE;
}
static gboolean on_files(WebKitWebView *web, WebKitFileChooserRequest *r, cw_page *p) {
    (void)web;
    TELL(p, files, webkit_file_chooser_request_get_select_multiple(r), webkit_file_chooser_request_get_mime_types(r), ask(ASK_FILES, g_object_ref(r)));
    return TRUE;
}
static gboolean on_credentials(WebKitWebView *web, WebKitAuthenticationRequest *r, cw_page *p) {
    (void)web;
    TELL(p, credentials, webkit_authentication_request_get_host(r), webkit_authentication_request_get_realm(r), webkit_authentication_request_is_retry(r), ask(ASK_CREDENTIALS, g_object_ref(r)));
    return TRUE;
}
static void on_notification_closed(WebKitNotification *n, cw_page *p) {
    guint64 number = webkit_notification_get_id(n);
    g_signal_handlers_disconnect_by_data(n, p);
    if (g_hash_table_remove(p->notices, &number)) TELL(p, notification_gone, number);
}
static gboolean on_notification(WebKitWebView *web, WebKitNotification *n, cw_page *p) {
    (void)web;
    guint64 number = webkit_notification_get_id(n);
    if (!g_hash_table_contains(p->notices, &number)) {
        g_hash_table_insert(p->notices, g_memdup2(&number, sizeof number), g_object_ref(n));
        g_signal_connect(n, "closed", G_CALLBACK(on_notification_closed), p);
    }
    TELL(p, notification, number, webkit_notification_get_title(n), webkit_notification_get_body(n));
    return TRUE;
}
void cw_page_notification_pressed(cw_page *p, uint64_t number) {
    WebKitNotification *n = g_hash_table_lookup(p->notices, &number);
    if (n) webkit_notification_clicked(n);
}
void cw_page_notification_closed(cw_page *p, uint64_t number) {
    WebKitNotification *n = g_hash_table_lookup(p->notices, &number);
    if (!n) return;
    g_object_ref(n);
    webkit_notification_close(n);
    g_object_unref(n);
}
static void on_found(WebKitFindController *f, guint count, cw_page *p) { (void)f; TELL(p, found, count == G_MAXUINT ? -1 : (int)count); }
static void on_not_found(WebKitFindController *f, cw_page *p) { (void)f; TELL(p, found, 0); }
struct cw_reply { WebKitScriptMessageReply *web; JSCContext *context; };
void cw_reply_send(cw_reply *r, const char *json, const char *error) {
    if (error) webkit_script_message_reply_return_error_message(r->web, error);
    else {
        JSCValue *value = json ? jsc_value_new_from_json(r->context, json) : NULL;
        if (!value) value = jsc_value_new_undefined(r->context);
        webkit_script_message_reply_return_value(r->web, value);
        g_object_unref(value);
    }
    webkit_script_message_reply_unref(r->web);
    g_object_unref(r->context);
    g_free(r);
}
static gboolean on_ask(WebKitUserContentManager *m, JSCValue *value, WebKitScriptMessageReply *reply, cw_page *p) {
    GSignalInvocationHint *hint = g_signal_get_invocation_hint(m);
    cw_reply *r = g_new(cw_reply, 1);
    *r = (cw_reply){webkit_script_message_reply_ref(reply), g_object_ref(jsc_value_get_context(value))};
    char *json = jsc_value_to_json(value, 0);
    if (p->asks) p->asks(p->ask_context, hint && hint->detail ? g_quark_to_string(hint->detail) : "", json ? json : "null", r);
    else cw_reply_send(r, NULL, "Nobody listens");
    g_free(json);
    return TRUE;
}
static void on_message(WebKitUserContentManager *m, JSCValue *value, cw_page *p) {
    GSignalInvocationHint *hint = g_signal_get_invocation_hint(m);
    char *json = jsc_value_to_json(value, 0);
    TELL(p, message, hint && hint->detail ? g_quark_to_string(hint->detail) : "", json ? json : "null");
    g_free(json);
}

/* ---- Pages ---- */

static cw_page *create(WebKitNetworkSession *session, WebKitWebView *related, cw_page_events tell) {
    cw_page *p = g_new0(cw_page, 1);
    p->notices = g_hash_table_new_full(g_int64_hash, g_int64_equal, g_free, g_object_unref);
    p->tell = tell, p->scale = 1;
    p->content = webkit_user_content_manager_new();
    WebKitSettings *s = related ? g_object_ref(webkit_web_view_get_settings(related)) : webkit_settings_new_with_settings(
        "default-font-family", "Liberation Serif", "serif-font-family", "Liberation Serif", "sans-serif-font-family", "Inter", "monospace-font-family", "JetBrains Mono",
        "enable-developer-extras", TRUE, "enable-media-stream", TRUE, "enable-webrtc", TRUE, "enable-mediasource", TRUE, "enable-smooth-scrolling", TRUE,
        // Every window a page opens comes to "create", which says whether the user asked for it; the app decides.
        "javascript-can-open-windows-automatically", TRUE, "media-playback-requires-user-gesture", FALSE,
        // On paper, as in other browsers: the page's colours and pictures behind its text cost ink and hide it.
        "print-backgrounds", FALSE, NULL);
    // For finding out why a page does not work.
    if (g_getenv("LARKSPUR_WEB_CONSOLE")) webkit_settings_set_enable_write_console_messages_to_stdout(s, TRUE);
    p->web = related ? g_object_new(WEBKIT_TYPE_WEB_VIEW, "settings", s, "user-content-manager", p->content, "related-view", related, NULL)
        : g_object_new(WEBKIT_TYPE_WEB_VIEW, "display", cw_display(), "settings", s, "user-content-manager", p->content, "network-session", session, NULL);
    // It is ours already. One more reference, and neither it nor its sound would ever end.
    g_object_unref(s);
    p->session = webkit_web_view_get_network_session(p->web);
    p->view = webkit_web_view_get_wpe_view(p->web);
    p->window = wpe_view_get_toplevel(p->view);
    g_object_set_data(G_OBJECT(p->window), "page", p);
    cw_view_set_page(p->view, p);
    p->method = cw_method_new(p);
    webkit_web_view_set_input_method_context(p->web, p->method);

    g_signal_connect(p->web, "notify", G_CALLBACK(on_notify), p);
    g_signal_connect(p->web, "load-changed", G_CALLBACK(on_load), p);
    g_signal_connect(p->web, "load-failed", G_CALLBACK(on_failed), p);
    g_signal_connect(p->web, "load-failed-with-tls-errors", G_CALLBACK(on_certificate), p);
    g_signal_connect(p->web, "decide-policy", G_CALLBACK(on_policy), p);
    g_signal_connect(p->web, "create", G_CALLBACK(on_create), p);
    g_signal_connect(p->web, "ready-to-show", G_CALLBACK(on_ready), p);
    g_signal_connect(p->web, "close", G_CALLBACK(on_close), p);
    g_signal_connect(p->web, "web-process-terminated", G_CALLBACK(on_crash), p);
    g_signal_connect(p->web, "enter-fullscreen", G_CALLBACK(on_fullscreen), p);
    g_signal_connect(p->web, "leave-fullscreen", G_CALLBACK(on_no_fullscreen), p);
    g_signal_connect(p->web, "mouse-target-changed", G_CALLBACK(on_target), p);
    g_signal_connect(p->web, "context-menu", G_CALLBACK(on_menu), p);
    g_signal_connect(p->web, "show-option-menu", G_CALLBACK(on_options), p);
    g_signal_connect(p->web, "script-dialog", G_CALLBACK(on_dialog), p);
    g_signal_connect(p->web, "permission-request", G_CALLBACK(on_permission), p);
    g_signal_connect(p->web, "run-file-chooser", G_CALLBACK(on_files), p);
    g_signal_connect(p->web, "authenticate", G_CALLBACK(on_credentials), p);
    g_signal_connect(p->web, "show-notification", G_CALLBACK(on_notification), p);
    WebKitFindController *find = webkit_web_view_get_find_controller(p->web);
    g_signal_connect(find, "counted-matches", G_CALLBACK(on_found), p);
    g_signal_connect(find, "failed-to-find-text", G_CALLBACK(on_not_found), p);
    g_signal_connect(p->content, "script-message-received", G_CALLBACK(on_message), p);
    g_signal_connect(p->content, "script-message-with-reply-received", G_CALLBACK(on_ask), p);
    p->worlds = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, (GDestroyNotify)g_ptr_array_unref);
    g_object_set_data(G_OBJECT(p->web), "cw-page", p);
    return p;
}
cw_page *cw_page_create_for(cw_page *page, cw_page_events tell) { return create(NULL, page->web, tell); }
/* Called from session.c, which knows what a session is. */
cw_page *cw_page_create_in(WebKitNetworkSession *session, cw_page_events tell) { return create(session, NULL, tell); }

void cw_page_destroy(cw_page *p) {
    GHashTableIter all;
    gpointer notice;
    g_hash_table_iter_init(&all, p->notices);
    while (g_hash_table_iter_next(&all, NULL, &notice)) g_signal_handlers_disconnect_by_data(notice, p);
    g_hash_table_unref(p->notices);
    g_signal_handlers_disconnect_by_data(p->web, p);
    g_signal_handlers_disconnect_by_data(webkit_web_view_get_find_controller(p->web), p);
    g_signal_handlers_disconnect_by_data(p->content, p);
    g_object_set_data(G_OBJECT(p->web), "cw-page", NULL);
    cw_method_leave(p->method);
    cw_view_set_page(p->view, NULL);
    g_object_set_data(G_OBJECT(p->window), "page", NULL);
    g_clear_object(&p->pending);
    g_clear_object(&p->shown);
    g_object_unref(p->web);
    g_object_unref(p->content);
    g_object_unref(p->method);
    g_free(p->address);
    g_clear_object(&p->refused);
    g_free(p->target);
    g_free(p->typed_around);
    g_hash_table_unref(p->worlds);
    g_free(p);
}

void cw_page_load(cw_page *p, const char *address) { webkit_web_view_load_uri(p->web, address); }
void cw_page_load_html(cw_page *p, const char *html, const char *address) { webkit_web_view_load_alternate_html(p->web, html, address, address); }
void cw_page_reload(cw_page *p, bool all) { if (all) webkit_web_view_reload_bypass_cache(p->web); else webkit_web_view_reload(p->web); }
void cw_page_stop(cw_page *p) { webkit_web_view_stop_loading(p->web); }
static WebKitBackForwardListItem *item_at(cw_page *p, int steps) { return webkit_back_forward_list_get_nth_item(webkit_web_view_get_back_forward_list(p->web), steps); }
bool cw_page_can_move(cw_page *p, int steps) { return item_at(p, steps) != NULL; }
void cw_page_move(cw_page *p, int steps) {
    WebKitBackForwardListItem *item = item_at(p, steps);
    if (item) webkit_web_view_go_to_back_forward_list_item(p->web, item);
}
void cw_page_list(cw_page *p, bool after, void *context, void (*each)(void *, const char *, const char *)) {
    for (int i = 1; i <= 100; i++) {
        WebKitBackForwardListItem *item = item_at(p, after ? i : -i);
        if (!item) return;
        const char *title = webkit_back_forward_list_item_get_title(item);
        each(context, webkit_back_forward_list_item_get_uri(item), title ? title : "");
    }
}
const char *cw_page_title(cw_page *p) { return webkit_web_view_get_title(p->web); }
void cw_page_trust(cw_page *p, const char *host) { if (p->refused) webkit_network_session_allow_tls_certificate_for_host(p->session, p->refused, host); }
const char *cw_page_address(cw_page *p) { return p->address; }
const char *cw_page_target(cw_page *p) { return p->target; }
double cw_page_progress(cw_page *p) { return webkit_web_view_get_estimated_load_progress(p->web); }
bool cw_page_is_loading(cw_page *p) { return webkit_web_view_is_loading(p->web); }
bool cw_page_makes_sound(cw_page *p) { return webkit_web_view_is_playing_audio(p->web); }
bool cw_page_is_muted(cw_page *p) { return webkit_web_view_get_is_muted(p->web); }
void cw_page_mute(cw_page *p, bool yes) { webkit_web_view_set_is_muted(p->web, yes); }
static int capture(WebKitMediaCaptureState s) { return s == WEBKIT_MEDIA_CAPTURE_STATE_ACTIVE ? 1 : s == WEBKIT_MEDIA_CAPTURE_STATE_MUTED ? 2 : 0; }
int cw_page_camera(cw_page *p) { return capture(webkit_web_view_get_camera_capture_state(p->web)); }
int cw_page_microphone(cw_page *p) { return capture(webkit_web_view_get_microphone_capture_state(p->web)); }
void cw_page_stop_capture(cw_page *p) {
    webkit_web_view_set_camera_capture_state(p->web, WEBKIT_MEDIA_CAPTURE_STATE_NONE);
    webkit_web_view_set_microphone_capture_state(p->web, WEBKIT_MEDIA_CAPTURE_STATE_NONE);
    webkit_web_view_set_display_capture_state(p->web, WEBKIT_MEDIA_CAPTURE_STATE_NONE);
}
int cw_page_protection(cw_page *p, char **issuer) {
    GTlsCertificate *certificate = NULL;
    GTlsCertificateFlags errors = 0;
    if (!webkit_web_view_get_tls_info(p->web, &certificate, &errors)) return 0;
    if (issuer) *issuer = g_tls_certificate_get_issuer_name(certificate);
    return errors ? 2 : 1;
}
bool cw_page_color(cw_page *p, float rgba[4]) {
    WebKitColor c;
    if (!webkit_web_view_get_theme_color(p->web, &c)) return false;
    rgba[0] = (float)c.red, rgba[1] = (float)c.green, rgba[2] = (float)c.blue, rgba[3] = (float)c.alpha;
    return true;
}
static void give(WebKitImage *image, void *context, cw_pixels then) {
    if (!image) return then(context, NULL, 0, 0, 0);
    // The picture keeps these, and they go with it.
    GBytes *bytes = webkit_image_as_bytes(image);
    then(context, g_bytes_get_data(bytes, NULL), webkit_image_get_width(image), webkit_image_get_height(image), webkit_image_get_stride(image));
}
void cw_page_icon(cw_page *p, void *context, cw_pixels then) {
    WebKitImageList *all = webkit_web_view_get_page_icons(p->web);
    WebKitImage *best = NULL;
    for (gsize i = 0; all && i < webkit_image_list_get_length(all); i++) {
        WebKitImage *one = webkit_image_list_get(all, i);
        if (!best || webkit_image_get_width(one) > webkit_image_get_width(best)) best = one;
    }
    give(best, context, then);
}
typedef struct { void *context; void (*then)(); } Wait;
static Wait *wait_for(void *context, void (*then)()) { Wait *w = g_new(Wait, 1); *w = (Wait){context, then}; return w; }
static void on_snapshot(GObject *web, GAsyncResult *result, gpointer data) {
    Wait *w = data;
    WebKitImage *image = webkit_web_view_get_snapshot_finish(WEBKIT_WEB_VIEW(web), result, NULL);
    give(image, w->context, (cw_pixels)w->then);
    g_clear_object(&image);
    g_free(w);
}
void cw_page_snapshot(cw_page *p, void *context, cw_pixels then) {
    webkit_web_view_get_snapshot(p->web, WEBKIT_SNAPSHOT_REGION_VISIBLE, WEBKIT_SNAPSHOT_OPTIONS_NONE, NULL, on_snapshot, wait_for(context, (void (*)())then));
}
uint8_t *cw_page_state(cw_page *p, size_t *size) {
    WebKitWebViewSessionState *state = webkit_web_view_get_session_state(p->web);
    GBytes *bytes = webkit_web_view_session_state_serialize(state);
    const void *data = g_bytes_get_data(bytes, size);
    uint8_t *copy = malloc(*size ? *size : 1);
    if (copy && *size) memcpy(copy, data, *size);
    g_bytes_unref(bytes);
    webkit_web_view_session_state_unref(state);
    return copy;
}
bool cw_page_restore(cw_page *p, const uint8_t *data, size_t size) {
    GBytes *bytes = g_bytes_new(data, size);
    WebKitWebViewSessionState *state = webkit_web_view_session_state_new(bytes);
    g_bytes_unref(bytes);
    if (!state) return false;
    webkit_web_view_restore_session_state(p->web, state);
    webkit_web_view_session_state_unref(state);
    WebKitBackForwardListItem *now = item_at(p, 0);
    if (now) webkit_web_view_go_to_back_forward_list_item(p->web, now);
    return now != NULL;
}

/* ---- What the user does ---- */

void cw_page_resize(cw_page *p, int width, int height, double scale) {
    if (scale != p->scale) wpe_toplevel_scale_changed(p->window, scale), p->scale = scale;
    wpe_toplevel_resized(p->window, width, height);
    wpe_view_resized(p->view, width, height);
}
void cw_page_show(cw_page *p, bool visible, bool active, bool focused) {
    if (visible != wpe_view_get_mapped(p->view)) { if (visible) wpe_view_map(p->view); else wpe_view_unmap(p->view); }
    const WPEToplevelState now = wpe_toplevel_get_state(p->window), new = active ? now | WPE_TOPLEVEL_STATE_ACTIVE : now & ~WPE_TOPLEVEL_STATE_ACTIVE;
    if (new != now) wpe_toplevel_state_changed(p->window, new);
    if (focused != wpe_view_get_has_focus(p->view)) { if (focused) wpe_view_focus_in(p->view); else wpe_view_focus_out(p->view); }
}
void cw_page_left_fullscreen(cw_page *p) {
    if (!p->is_fullscreen) return;
    const WPEToplevelState now = wpe_toplevel_get_state(p->window);
    wpe_toplevel_state_changed(p->window, now & ~WPE_TOPLEVEL_STATE_FULLSCREEN);
}
static WPEModifiers modifiers_of(uint32_t m) {
    // Pages expect what is usual on Linux: Control for what is Command here.
    guint all = 0;
    if (m & 1) all |= WPE_MODIFIER_KEYBOARD_SHIFT;
    if (m & (2 | 8)) all |= WPE_MODIFIER_KEYBOARD_CONTROL;
    if (m & 4) all |= WPE_MODIFIER_KEYBOARD_ALT;
    if (m & 256) all |= WPE_MODIFIER_POINTER_BUTTON1;
    if (m & 512) all |= WPE_MODIFIER_POINTER_BUTTON2;
    if (m & 1024) all |= WPE_MODIFIER_POINTER_BUTTON3;
    return (WPEModifiers)all;
}
static guint32 in_ms(double time) { return (guint32)(guint64)(time * 1000); }
static void send(cw_page *p, WPEEvent *e) { wpe_view_event(p->view, e); wpe_event_unref(e); }
void cw_page_mouse(cw_page *p, cw_mouse what, int button, double x, double y, uint32_t modifiers, int count, double time) {
    const WPEModifiers m = modifiers_of(modifiers);
    if (what == CW_DOWN) p->press_x = x, p->press_y = y;
    if (what == CW_DOWN || what == CW_UP)
        send(p, wpe_event_pointer_button_new(what == CW_DOWN ? WPE_EVENT_POINTER_DOWN : WPE_EVENT_POINTER_UP, p->view, WPE_INPUT_SOURCE_MOUSE, in_ms(time), m, (guint)button, x, y, what == CW_DOWN ? (guint)count : 0));
    else
        send(p, wpe_event_pointer_move_new(what == CW_MOVE ? WPE_EVENT_POINTER_MOVE : what == CW_ENTER ? WPE_EVENT_POINTER_ENTER : WPE_EVENT_POINTER_LEAVE, p->view, WPE_INPUT_SOURCE_MOUSE, in_ms(time), m, x, y, 0, 0));
}
void cw_page_scroll(cw_page *p, double x, double y, double dx, double dy, bool is_trackpad, bool ends, uint32_t modifiers, double time) {
    send(p, wpe_event_scroll_new(p->view, is_trackpad ? WPE_INPUT_SOURCE_TOUCHPAD : WPE_INPUT_SOURCE_MOUSE, in_ms(time), modifiers_of(modifiers), dx, dy, is_trackpad, ends, x, y));
}
void cw_page_key(cw_page *p, bool down, uint32_t code, uint32_t symbol, uint32_t modifiers, double time) {
    send(p, wpe_event_keyboard_new(down ? WPE_EVENT_KEYBOARD_KEY_DOWN : WPE_EVENT_KEYBOARD_KEY_UP, p->view, WPE_INPUT_SOURCE_KEYBOARD, in_ms(time), modifiers_of(modifiers), code, symbol));
}

void cw_page_command(cw_page *p, const char *name, const char *argument) {
    if (argument) webkit_web_view_execute_editing_command_with_argument(p->web, name, argument); else webkit_web_view_execute_editing_command(p->web, name);
}
static void on_can(GObject *web, GAsyncResult *result, gpointer data) {
    Wait *w = data;
    ((void (*)(void *, bool))w->then)(w->context, webkit_web_view_can_execute_editing_command_finish(WEBKIT_WEB_VIEW(web), result, NULL));
    g_free(w);
}
void cw_page_can(cw_page *p, const char *command, void *context, void (*then)(void *, bool)) {
    webkit_web_view_can_execute_editing_command(p->web, command, NULL, on_can, wait_for(context, (void (*)())then));
}
void cw_page_zoom(cw_page *p, double level) { webkit_web_view_set_zoom_level(p->web, level); }
double cw_page_get_zoom(cw_page *p) { return webkit_web_view_get_zoom_level(p->web); }
double cw_page_magnification(cw_page *p) { return webkit_web_view_get_magnification(p->web); }
void cw_page_find(cw_page *p, const char *text, bool backwards) {
    WebKitFindController *f = webkit_web_view_get_find_controller(p->web);
    // What was marked before is not painted over otherwise.
    webkit_find_controller_search_finish(f);
    if (!text || !*text) return;
    const guint32 how = WEBKIT_FIND_OPTIONS_CASE_INSENSITIVE | WEBKIT_FIND_OPTIONS_WRAP_AROUND | (backwards ? WEBKIT_FIND_OPTIONS_BACKWARDS : 0);
    webkit_find_controller_count_matches(f, text, how, 1000);
    webkit_find_controller_search(f, text, how, 1000);
}
void cw_page_find_next(cw_page *p, bool backwards) {
    WebKitFindController *f = webkit_web_view_get_find_controller(p->web);
    if (backwards) webkit_find_controller_search_previous(f); else webkit_find_controller_search_next(f);
}
static void on_saved(GObject *web, GAsyncResult *result, gpointer data) {
    Wait *w = data;
    ((void (*)(void *, bool))w->then)(w->context, webkit_web_view_save_to_file_finish(WEBKIT_WEB_VIEW(web), result, NULL));
    g_free(w);
}
void cw_page_save(cw_page *p, const char *path, void *context, void (*then)(void *, bool)) {
    GFile *file = g_file_new_for_path(path);
    webkit_web_view_save_to_file(p->web, file, WEBKIT_SAVE_MODE_MHTML, NULL, on_saved, wait_for(context, (void (*)())then));
    g_object_unref(file);
}
void cw_page_inspect(cw_page *p) { webkit_web_view_toggle_inspector(p->web); }

/* ---- Scripts and rules ---- */

static const char *const kWorld = "Larkspur";
static void on_run(GObject *web, GAsyncResult *result, gpointer data) {
    Wait *w = data;
    JSCValue *value = webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(web), result, NULL);
    char *json = value ? jsc_value_to_json(value, 0) : NULL;
    if (w->then) ((void (*)(void *, const char *))w->then)(w->context, json);
    g_free(json);
    g_clear_object(&value);
    g_free(w);
}
void cw_page_run(cw_page *p, const char *script, void *context, void (*then)(void *, const char *)) {
    webkit_web_view_evaluate_javascript(p->web, script, -1, kWorld, NULL, NULL, on_run, wait_for(context, (void (*)())then));
}
void cw_page_add_script(cw_page *p, const char *script, const char *message, bool at_start) {
    if (message) webkit_user_content_manager_register_script_message_handler(p->content, message, kWorld);
    WebKitUserScript *s = webkit_user_script_new_for_world(script, WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES, at_start ? WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START : WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_END, kWorld, NULL, NULL);
    webkit_user_content_manager_add_script(p->content, s);
    webkit_user_script_unref(s);
}
void cw_page_add_own_script(cw_page *p, const char *script) {
    WebKitUserScript *s = webkit_user_script_new(script, WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES, WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, NULL, NULL);
    webkit_user_content_manager_add_script(p->content, s);
    webkit_user_script_unref(s);
}
void cw_page_add_style(cw_page *p, const char *css) {
    WebKitUserStyleSheet *s = webkit_user_style_sheet_new(css, WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES, WEBKIT_USER_STYLE_LEVEL_USER, NULL, NULL);
    webkit_user_content_manager_add_style_sheet(p->content, s);
    webkit_user_style_sheet_unref(s);
}
void cw_page_add_rules(cw_page *p, cw_rules *r) { webkit_user_content_manager_add_filter(p->content, (WebKitUserContentFilter *)r); }
void cw_page_remove_rules(cw_page *p) { webkit_user_content_manager_remove_all_filters(p->content); }
void cw_page_remove_rules_named(cw_page *p, const char *name) { webkit_user_content_manager_remove_filter_by_id(p->content, name); }

/* What belongs to a world, to take it away again: scripts, then styles. */
static GPtrArray *group_of(cw_page *p, const char *group, int kind) {
    char *key = g_strdup_printf("%d:%s", kind, group);
    GPtrArray *all = g_hash_table_lookup(p->worlds, key);
    if (!all) {
        all = g_ptr_array_new_with_free_func(kind ? (GDestroyNotify)webkit_user_style_sheet_unref : (GDestroyNotify)webkit_user_script_unref);
        g_hash_table_insert(p->worlds, key, all);
    } else g_free(key);
    return all;
}
void cw_page_add_world_script(cw_page *p, const char *group, const char *world, const char *script, const char *const *allow, const char *const *block, bool all_frames, bool at_start) {
    WebKitUserContentInjectedFrames frames = all_frames ? WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES : WEBKIT_USER_CONTENT_INJECT_TOP_FRAME;
    WebKitUserScriptInjectionTime time = at_start ? WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START : WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_END;
    WebKitUserScript *s = world ? webkit_user_script_new_for_world(script, frames, time, world, allow, block) : webkit_user_script_new(script, frames, time, allow, block);
    webkit_user_content_manager_add_script(p->content, s);
    g_ptr_array_add(group_of(p, group, 0), s);
}
void cw_page_add_world_style(cw_page *p, const char *group, const char *world, const char *css, const char *const *allow, const char *const *block, bool all_frames) {
    WebKitUserContentInjectedFrames frames = all_frames ? WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES : WEBKIT_USER_CONTENT_INJECT_TOP_FRAME;
    // Of the user's level: WPE does not apply sheets of the author's level that are given this way.
    WebKitUserStyleSheet *s = world ? webkit_user_style_sheet_new_for_world(css, frames, WEBKIT_USER_STYLE_LEVEL_USER, world, allow, block)
        : webkit_user_style_sheet_new(css, frames, WEBKIT_USER_STYLE_LEVEL_USER, allow, block);
    webkit_user_content_manager_add_style_sheet(p->content, s);
    g_ptr_array_add(group_of(p, group, 1), s);
}
void cw_page_remove_group(cw_page *p, const char *group) {
    GPtrArray *scripts = group_of(p, group, 0), *styles = group_of(p, group, 1);
    for (guint i = 0; i < scripts->len; i++) webkit_user_content_manager_remove_script(p->content, scripts->pdata[i]);
    for (guint i = 0; i < styles->len; i++) webkit_user_content_manager_remove_style_sheet(p->content, styles->pdata[i]);
    g_ptr_array_set_size(scripts, 0);
    g_ptr_array_set_size(styles, 0);
}
typedef struct { void *context; void (*then)(void *, const char *, const char *); } Evaluation;
static void on_evaluated(GObject *web, GAsyncResult *result, gpointer data) {
    Evaluation *e = data;
    GError *error = NULL;
    JSCValue *value = webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(web), result, &error);
    char *json = value && !jsc_value_is_undefined(value) ? jsc_value_to_json(value, 0) : NULL;
    e->then(e->context, json, error ? error->message : NULL);
    g_free(json);
    g_clear_object(&value);
    g_clear_error(&error);
    g_free(e);
}
void cw_page_evaluate(cw_page *p, const char *world, const char *script, const char *source, void *context, void (*then)(void *, const char *, const char *)) {
    Evaluation *e = g_new(Evaluation, 1);
    *e = (Evaluation){context, then};
    webkit_web_view_evaluate_javascript(p->web, script, -1, world, source, NULL, on_evaluated, e);
}
void cw_page_listen(cw_page *p, const char *name, const char *world) { webkit_user_content_manager_register_script_message_handler_with_reply(p->content, name, world); }
void cw_page_on_ask(cw_page *p, void *context, void (*asks)(void *, const char *, const char *, cw_reply *)) { p->ask_context = context, p->asks = asks; }
static void on_called(GObject *web, GAsyncResult *result, gpointer data) {
    Wait *w = data;
    JSCValue *value = webkit_web_view_call_async_javascript_function_finish(WEBKIT_WEB_VIEW(web), result, NULL);
    char *json = value && !jsc_value_is_undefined(value) ? jsc_value_to_json(value, 0) : NULL;
    ((void (*)(void *, const char *))w->then)(w->context, json);
    g_free(json);
    g_clear_object(&value);
    g_free(w);
}
void cw_page_call(cw_page *p, const char *world, const char *body, const char *argument, void *context, void (*then)(void *, const char *)) {
    GVariantDict arguments;
    g_variant_dict_init(&arguments, NULL);
    g_variant_dict_insert(&arguments, "value", "s", argument ? argument : "null");
    char *wrapped = g_strdup_printf("value = JSON.parse(value);\n%s", body);
    webkit_web_view_call_async_javascript_function(p->web, wrapped, -1, g_variant_dict_end(&arguments), world, NULL, NULL, on_called, wait_for(context, (void (*)())then));
    g_free(wrapped);
}
void cw_page_set_agent(cw_page *p, const char *agent) { webkit_settings_set_user_agent(webkit_web_view_get_settings(p->web), agent); }
void cw_page_set_javascript(cw_page *p, bool yes) { webkit_settings_set_enable_javascript(webkit_web_view_get_settings(p->web), yes); }

static void on_rules(GObject *store, GAsyncResult *result, gpointer data) {
    Wait *w = data;
    WebKitUserContentFilter *filter = webkit_user_content_filter_store_save_finish(WEBKIT_USER_CONTENT_FILTER_STORE(store), result, NULL);
    ((void (*)(void *, cw_rules *))w->then)(w->context, (cw_rules *)filter);
    g_free(w);
}
void cw_rules_load(const char *folder, const char *name, const char *json, void *context, void (*then)(void *, cw_rules *)) {
    WebKitUserContentFilterStore *store = webkit_user_content_filter_store_new(folder);
    GBytes *bytes = g_bytes_new(json, strlen(json));
    webkit_user_content_filter_store_save(store, name, bytes, NULL, on_rules, wait_for(context, (void (*)())then));
    g_bytes_unref(bytes);
    g_object_unref(store);
}

/* ---- Printing ---- */

/* Our WebKit has these; an older one, while it is being built, does not. */
typedef void (*PrintToPDF)(WebKitWebView *, double, double, double, double, double, double, double, GCancellable *, GAsyncReadyCallback, gpointer);
typedef GBytes *(*PrintToPDFFinish)(WebKitWebView *, GAsyncResult *, GError **);
static PrintToPDF print_to_pdf(void) {
    static PrintToPDF found;
    static bool looked;
    if (!looked) looked = true, found = (PrintToPDF)dlsym(RTLD_DEFAULT, "webkit_web_view_print_to_pdf");
    return found;
}
bool cw_can_print(void) { return print_to_pdf() && dlsym(RTLD_DEFAULT, "webkit_web_view_print_to_pdf_finish"); }
typedef struct { void *context; void (*then)(void *, const uint8_t *, size_t, const char *); } Printing;
static void on_printed(GObject *web, GAsyncResult *result, gpointer data) {
    Printing *w = data;
    GError *error = NULL;
    PrintToPDFFinish finish = (PrintToPDFFinish)dlsym(RTLD_DEFAULT, "webkit_web_view_print_to_pdf_finish");
    GBytes *bytes = finish(WEBKIT_WEB_VIEW(web), result, &error);
    gsize size = 0;
    const uint8_t *pdf = bytes ? g_bytes_get_data(bytes, &size) : NULL;
    w->then(w->context, pdf, size, error ? error->message : bytes ? NULL : "Nothing was made");
    if (bytes) g_bytes_unref(bytes);
    g_clear_error(&error);
    g_free(w);
}
void cw_page_print_pdf(cw_page *p, double width, double height, double top, double right, double bottom, double left, double scale,
                       void *context, void (*then)(void *, const uint8_t *, size_t, const char *)) {
    if (!cw_can_print()) { then(context, NULL, 0, "This version of the web engine can't print."); return; }
    Printing *w = g_new(Printing, 1);
    *w = (Printing){context, then};
    print_to_pdf()(p->web, width, height, top, right, bottom, left, scale, NULL, on_printed, w);
}
