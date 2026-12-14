#include <curl/curl.h>
/* Swift can't call functions that take any number of things. */
static inline CURLcode lk_set_long(CURL *c, CURLoption o, long v) { return curl_easy_setopt(c, o, v); }
static inline CURLcode lk_set_text(CURL *c, CURLoption o, const char *v) { return curl_easy_setopt(c, o, v); }
static inline CURLcode lk_set_list(CURL *c, CURLoption o, struct curl_slist *v) { return curl_easy_setopt(c, o, v); }
static inline CURLcode lk_set_data(CURL *c, CURLoption o, void *v) { return curl_easy_setopt(c, o, v); }
static inline CURLcode lk_set_call(CURL *c, CURLoption o, size_t (*f)(char *, size_t, size_t, void *)) { return curl_easy_setopt(c, o, f); }
static inline CURLcode lk_get_socket(CURL *c, curl_socket_t *s) { return curl_easy_getinfo(c, CURLINFO_ACTIVESOCKET, s); }
static inline CURLcode lk_get_long(CURL *c, CURLINFO i, long *v) { return curl_easy_getinfo(c, i, v); }

/* Which server takes the mail of a domain. */
#include <arpa/nameser.h>
#include <netinet/in.h>
#include <resolv.h>
static inline int lk_mail_server(const char *domain, char *out, int size) {
    unsigned char answer[8192];
    int n = res_query(domain, ns_c_in, ns_t_mx, answer, sizeof answer), best = 1 << 20;
    ns_msg m;
    if (n <= 0 || n > (int)sizeof answer || ns_initparse(answer, n, &m) < 0) return 0;
    for (int i = 0; i < ns_msg_count(m, ns_s_an); i++) {
        ns_rr r;
        char name[NS_MAXDNAME];
        if (ns_parserr(&m, ns_s_an, i, &r) || ns_rr_type(r) != ns_t_mx || ns_rr_rdlen(r) < 3) continue;
        int order = ns_get16(ns_rr_rdata(r));
        if (order >= best || dn_expand(ns_msg_base(m), ns_msg_end(m), ns_rr_rdata(r) + 2, name, sizeof name) < 0 || (int)strlen(name) >= size) continue;
        best = order;
        strcpy(out, name);
    }
    return best < 1 << 20;
}
