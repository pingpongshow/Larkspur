/* What is kept between visits, and downloads. */
#include "shared.h"
#include <string.h>

struct cw_session { WebKitNetworkSession *web; cw_session_events tell; };
struct cw_download { WebKitDownload *web; cw_session *session; bool has_failed; };
cw_page *cw_page_create_in(WebKitNetworkSession *, cw_page_events);
cw_page *cw_page_create(cw_session *s, cw_page_events tell) { return cw_page_create_in(s->web, tell); }

#define TELL(d, news, name) (d)->session->tell.download((d)->session->tell.context, d, news, name)
/* It waits until it is told where to. */
static gboolean on_name(WebKitDownload *web, const char *name, cw_download *d) { (void)web; TELL(d, CW_DOWNLOAD_STARTS, name && *name ? name : "Download"); return TRUE; }
static void on_more(WebKitDownload *web, guint64 size, cw_download *d) { (void)web; (void)size; TELL(d, CW_DOWNLOAD_GROWS, NULL); }
static void on_failed(WebKitDownload *web, GError *error, cw_download *d) { (void)web; d->has_failed = true; TELL(d, CW_DOWNLOAD_FAILS, error->message); }
static void on_finished(WebKitDownload *web, cw_download *d) {
    if (!d->has_failed) TELL(d, CW_DOWNLOAD_ENDS, NULL);
    g_signal_handlers_disconnect_by_data(web, d);
    g_object_unref(web);
    g_free(d);
}
static void on_download(WebKitNetworkSession *web, WebKitDownload *download, cw_session *s) {
    (void)web;
    cw_download *d = g_new0(cw_download, 1);
    d->web = g_object_ref(download), d->session = s;
    g_signal_connect(download, "decide-destination", G_CALLBACK(on_name), d);
    g_signal_connect(download, "received-data", G_CALLBACK(on_more), d);
    g_signal_connect(download, "failed", G_CALLBACK(on_failed), d);
    g_signal_connect(download, "finished", G_CALLBACK(on_finished), d);
}
void cw_download_to(cw_download *d, const char *path) {
    webkit_download_set_allow_overwrite(d->web, FALSE);
    webkit_download_set_destination(d->web, path);
}
void cw_download_cancel(cw_download *d) { webkit_download_cancel(d->web); }
double cw_download_progress(cw_download *d) { return webkit_download_get_estimated_progress(d->web); }
uint64_t cw_download_size(cw_download *d) { return webkit_download_get_received_data_length(d->web); }
const char *cw_download_address(cw_download *d) { return webkit_uri_request_get_uri(webkit_download_get_request(d->web)); }

cw_session *cw_session_create(const char *data, const char *cache, cw_session_events tell) {
    cw_session *s = g_new0(cw_session, 1);
    s->tell = tell;
    s->web = data ? webkit_network_session_new(data, cache) : webkit_network_session_new_ephemeral();
    WebKitWebsiteDataManager *manager = webkit_network_session_get_website_data_manager(s->web);
    webkit_website_data_manager_set_favicons_enabled(manager, TRUE);
    webkit_network_session_set_itp_enabled(s->web, TRUE);
    webkit_network_session_set_tls_errors_policy(s->web, WEBKIT_TLS_ERRORS_POLICY_FAIL);
    // Passwords belong to the system's keychain.
    webkit_network_session_set_persistent_credential_storage_enabled(s->web, FALSE);
    WebKitCookieManager *cookies = webkit_network_session_get_cookie_manager(s->web);
    if (data) {
        char *file = g_build_filename(data, "cookies.sqlite", NULL);
        webkit_cookie_manager_set_persistent_storage(cookies, file, WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE);
        g_free(file);
    }
    webkit_cookie_manager_set_accept_policy(cookies, WEBKIT_COOKIE_POLICY_ACCEPT_NO_THIRD_PARTY);
    g_signal_connect(s->web, "download-started", G_CALLBACK(on_download), s);
    return s;
}
void cw_session_destroy(cw_session *s) {
    g_signal_handlers_disconnect_by_data(s->web, s);
    g_object_unref(s->web);
    g_free(s);
}
void cw_session_download(cw_session *s, const char *address) { g_object_unref(webkit_network_session_download_uri(s->web, address)); }

typedef struct { void *context; void (*each)(void *, const char *, int); } Followers;
static void on_followers(GObject *session, GAsyncResult *result, gpointer data) {
    Followers *f = data;
    GList *all = webkit_network_session_get_itp_summary_finish(WEBKIT_NETWORK_SESSION(session), result, NULL);
    for (GList *i = all; i; i = i->next) f->each(f->context, webkit_itp_third_party_get_domain(i->data), (int)g_list_length(webkit_itp_third_party_get_first_parties(i->data)));
    g_list_free_full(all, (GDestroyNotify)webkit_itp_third_party_unref);
    f->each(f->context, NULL, 0);
    g_free(f);
}
void cw_session_followers(cw_session *s, void *context, void (*each)(void *, const char *, int)) {
    Followers *f = g_new(Followers, 1);
    *f = (Followers){context, each};
    webkit_network_session_get_itp_summary(s->web, NULL, on_followers, f);
}
typedef struct { void *context; void (*then)(void *); } Forget;
static void on_forgotten(GObject *manager, GAsyncResult *result, gpointer data) {
    Forget *f = data;
    webkit_website_data_manager_clear_finish(WEBKIT_WEBSITE_DATA_MANAGER(manager), result, NULL);
    if (f->then) f->then(f->context);
    g_free(f);
}
void cw_session_forget(cw_session *s, double seconds, bool cookies, bool cache, void *context, void (*then)(void *)) {
    guint what = 0;
    if (cookies) what |= WEBKIT_WEBSITE_DATA_ALL & ~(guint)(WEBKIT_WEBSITE_DATA_DISK_CACHE | WEBKIT_WEBSITE_DATA_MEMORY_CACHE);
    if (cache) what |= WEBKIT_WEBSITE_DATA_DISK_CACHE | WEBKIT_WEBSITE_DATA_MEMORY_CACHE | WEBKIT_WEBSITE_DATA_DOM_CACHE;
    Forget *f = g_new(Forget, 1);
    *f = (Forget){context, then};
    webkit_website_data_manager_clear(webkit_network_session_get_website_data_manager(s->web), (WebKitWebsiteDataTypes)what, seconds > 0 ? (GTimeSpan)(seconds * 1e6) : 0, NULL, on_forgotten, f);
}

/* ---- A scheme of our own ---- */

struct cw_request { WebKitURISchemeRequest *web; };
typedef struct { void *context; void (*serve)(void *, cw_request *, const char *, cw_page *); } Scheme;
static void on_request(WebKitURISchemeRequest *request, gpointer data) {
    Scheme *s = data;
    cw_request *r = g_new(cw_request, 1);
    r->web = g_object_ref(request);
    WebKitWebView *web = webkit_uri_scheme_request_get_web_view(request);
    s->serve(s->context, r, webkit_uri_scheme_request_get_uri(request), web ? g_object_get_data(G_OBJECT(web), "cw-page") : NULL);
}
void cw_scheme_register(const char *scheme, void *context, void (*serve)(void *, cw_request *, const char *, cw_page *)) {
    Scheme *s = g_new(Scheme, 1);
    *s = (Scheme){context, serve};
    WebKitWebContext *web = webkit_web_context_get_default();
    webkit_web_context_register_uri_scheme(web, scheme, on_request, s, g_free);
    WebKitSecurityManager *security = webkit_web_context_get_security_manager(web);
    // Its pages are as safe as those of a protected connection, and may share what they allow to.
    webkit_security_manager_register_uri_scheme_as_secure(security, scheme);
    webkit_security_manager_register_uri_scheme_as_cors_enabled(security, scheme);
}
void cw_request_finish(cw_request *r, const uint8_t *data, size_t size, const char *type, const char *policy, bool shared) {
    GInputStream *stream = g_memory_input_stream_new_from_data(g_memdup2(data, size), (gssize)size, g_free);
    WebKitURISchemeResponse *response = webkit_uri_scheme_response_new(stream, (gint64)size);
    webkit_uri_scheme_response_set_content_type(response, type);
    SoupMessageHeaders *headers = soup_message_headers_new(SOUP_MESSAGE_HEADERS_RESPONSE);
    // The headers replace what was said of the kind, so it is said there too.
    soup_message_headers_append(headers, "Content-Type", type);
    if (policy) soup_message_headers_append(headers, "Content-Security-Policy", policy);
    if (shared) soup_message_headers_append(headers, "Access-Control-Allow-Origin", "*");
    soup_message_headers_append(headers, "X-Content-Type-Options", "nosniff");
    webkit_uri_scheme_response_set_http_headers(response, headers);
    webkit_uri_scheme_request_finish_with_response(r->web, response);
    g_object_unref(response);
    g_object_unref(stream);
    g_object_unref(r->web);
    g_free(r);
}
void cw_request_fail(cw_request *r, const char *reason) {
    GError *error = g_error_new_literal(G_IO_ERROR, G_IO_ERROR_NOT_FOUND, reason);
    webkit_uri_scheme_request_finish_error(r->web, error);
    g_error_free(error);
    g_object_unref(r->web);
    g_free(r);
}

void cw_sha256(const uint8_t *data, size_t size, char out[65]) {
    char *hex = g_compute_checksum_for_data(G_CHECKSUM_SHA256, data, size);
    g_strlcpy(out, hex, 65);
    g_free(hex);
}
