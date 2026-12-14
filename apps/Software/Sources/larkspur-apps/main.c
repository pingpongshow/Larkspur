// Apps in containers, for Software. Each line that it writes is one fact, with tabs in between.
//   larkspur-apps installed            app ID VERSION SIZE BRANCH NAME, for each
//   larkspur-apps look                 fetch the catalogue;  catalogue FOLDER
//   larkspur-apps updates              update ID, for each
//   larkspur-apps facts REF            size DOWNLOAD INSTALLED, then the permissions as they are written down
//   larkspur-apps install REF... | remove REF... | update [REF...] | automatic
// While it works: progress PERCENT TEXT. At the end: done, or error TEXT. SIGTERM stops it cleanly.
// All of it is for this user only, and needs no password.
#include <flatpak.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>

static const char *store = "flathub";
static GCancellable *cancel;

static char *plain(const char *text) {
    char *s = g_strdup(text ? text : "");
    for (char *c = s; *c; c++) if ((unsigned char)*c < 32) *c = ' ';
    return s;
}
static int failed(GError *error) {
    g_autofree char *text = plain(error ? error->message : "Something went wrong.");
    const char *kind = !error ? "other" : g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED) || g_error_matches(error, FLATPAK_ERROR, FLATPAK_ERROR_ABORTED) ? "stopped"
        : g_error_matches(error, FLATPAK_ERROR, FLATPAK_ERROR_OUT_OF_SPACE) || g_error_matches(error, G_IO_ERROR, G_IO_ERROR_NO_SPACE) ? "full"
        : error->domain == G_RESOLVER_ERROR || g_error_matches(error, G_IO_ERROR, G_IO_ERROR_HOST_NOT_FOUND) || g_error_matches(error, G_IO_ERROR, G_IO_ERROR_NETWORK_UNREACHABLE) || g_error_matches(error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT) || g_error_matches(error, G_IO_ERROR, G_IO_ERROR_HOST_UNREACHABLE) || g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CONNECTION_REFUSED) ? "network" : "other";
    printf("error\t%s\t%s\n", kind, text);
    return 1;
}
static void *wait_for_end(void *signals) {
    int which;
    sigwait(signals, &which);
    g_cancellable_cancel(cancel);
    return NULL;
}

// MARK: The store

/// Makes it known when that has not been done. Its file holds the key that all it offers is signed with.
static gboolean know_store(FlatpakInstallation *here, GError **error) {
    g_autoptr(FlatpakRemote) old = flatpak_installation_get_remote_by_name(here, store, cancel, NULL);
    if (old) return TRUE;
    const char *file = g_getenv("LARKSPUR_SOFTWARE_STORE");
    g_autofree char *data = NULL;
    gsize size = 0;
    if (!g_file_get_contents(file ? file : "/usr/share/larkspur/flathub.flatpakrepo", &data, &size, error)) return FALSE;
    g_autoptr(GBytes) bytes = g_bytes_new(data, size);
    g_autoptr(FlatpakRemote) new = flatpak_remote_new_from_file(store, bytes, error);
    return new && flatpak_installation_add_remote(here, new, TRUE, cancel, error);
}
static int look(FlatpakInstallation *here) {
    g_autoptr(GError) error = NULL;
    if (!know_store(here, &error)) return failed(error);
    if (!flatpak_installation_update_appstream_sync(here, store, NULL, NULL, cancel, &error)) return failed(error);
    g_autoptr(FlatpakRemote) remote = flatpak_installation_get_remote_by_name(here, store, cancel, &error);
    if (!remote) return failed(error);
    g_autoptr(GFile) folder = flatpak_remote_get_appstream_dir(remote, NULL);
    g_autofree char *path = g_file_get_path(folder);
    printf("catalogue\t%s\ndone\n", path);
    return 0;
}

// MARK: What there is

static int installed(FlatpakInstallation *here) {
    g_autoptr(GError) error = NULL;
    g_autoptr(GPtrArray) all = flatpak_installation_list_installed_refs_by_kind(here, FLATPAK_REF_KIND_APP, cancel, &error);
    if (!all) return failed(error);
    for (guint i = 0; i < all->len; i++) {
        FlatpakInstalledRef *ref = all->pdata[i];
        g_autofree char *version = plain(flatpak_installed_ref_get_appdata_version(ref)), *name = plain(flatpak_installed_ref_get_appdata_name(ref)), *full = flatpak_ref_format_ref(FLATPAK_REF(ref));
        printf("app\t%s\t%s\t%" G_GUINT64_FORMAT "\t%s\t%s\n", flatpak_ref_get_name(FLATPAK_REF(ref)), version, flatpak_installed_ref_get_installed_size(ref), full, name);
    }
    puts("done");
    return 0;
}
static int updates(FlatpakInstallation *here) {
    g_autoptr(GError) error = NULL;
    g_autoptr(GPtrArray) all = flatpak_installation_list_installed_refs_for_update(here, cancel, &error);
    if (!all) return failed(error);
    for (guint i = 0; i < all->len; i++)
        if (flatpak_ref_get_kind(all->pdata[i]) == FLATPAK_REF_KIND_APP) printf("update\t%s\n", flatpak_ref_get_name(all->pdata[i]));
    // Parts that several apps share come along without being named.
    printf("parts\t%u\ndone\n", all->len);
    return 0;
}
static int facts(FlatpakInstallation *here, const char *text) {
    g_autoptr(GError) error = NULL;
    g_autoptr(FlatpakRef) ref = flatpak_ref_parse(text, &error);
    if (!ref) return failed(error);
    g_autoptr(FlatpakRemoteRef) remote = flatpak_installation_fetch_remote_ref_sync(here, store, flatpak_ref_get_kind(ref), flatpak_ref_get_name(ref), flatpak_ref_get_arch(ref), flatpak_ref_get_branch(ref), cancel, &error);
    if (!remote) return failed(error);
    printf("size\t%" G_GUINT64_FORMAT "\t%" G_GUINT64_FORMAT "\n", flatpak_remote_ref_get_download_size(remote), flatpak_remote_ref_get_installed_size(remote));
    GBytes *rights = flatpak_remote_ref_get_metadata(remote);
    if (rights) {
        g_autofree char *all = g_strndup(g_bytes_get_data(rights, NULL), g_bytes_get_size(rights));
        g_auto(GStrv) lines = g_strsplit(all, "\n", -1);
        for (char **line = lines; *line; line++) if (**line) { g_autofree char *s = plain(*line); printf("right\t%s\n", s); }
    }
    puts("done");
    return 0;
}

// MARK: Changing it

typedef struct { guint64 all, before, now; int last; char *what; } Work;
static void tell(Work *w, int percent) {
    double part = w->all ? (w->before + w->now * (percent / 100.0)) / w->all : percent / 100.0;
    int whole = CLAMP((int)(part * 100), 0, 99);
    if (whole <= w->last) return;
    w->last = whole;
    printf("progress\t%d\t%s\n", whole, w->what ? w->what : "");
}
static gboolean ready(FlatpakTransaction *t, void *data) {
    Work *w = data;
    g_autolist(FlatpakTransactionOperation) all = flatpak_transaction_get_operations(t);
    // One more for each, as some have nothing to fetch and still take a moment.
    for (GList *l = all; l; l = l->next) w->all += flatpak_transaction_operation_get_download_size(l->data) + 1000000;
    printf("progress\t0\t\n");
    return TRUE;
}
static void moved(FlatpakTransactionProgress *p, void *data) { tell(data, flatpak_transaction_progress_get_progress(p)); }
static void begun(FlatpakTransaction *t, FlatpakTransactionOperation *o, FlatpakTransactionProgress *p, void *data) {
    Work *w = data;
    g_autoptr(FlatpakRef) ref = flatpak_ref_parse(flatpak_transaction_operation_get_ref(o), NULL);
    g_free(w->what);
    w->what = plain(ref ? flatpak_ref_get_name(ref) : "");
    w->now = flatpak_transaction_operation_get_download_size(o) + 1000000;
    flatpak_transaction_progress_set_update_frequency(p, 250);
    g_signal_connect(p, "changed", G_CALLBACK(moved), w);
}
static void ended(FlatpakTransaction *t, FlatpakTransactionOperation *o, const char *commit, int result, void *data) { Work *w = data; tell(w, 100); w->before += w->now; w->now = 0; }

static gboolean run(FlatpakTransaction *t, GError **error) {
    Work w = { .last = -1 };
    flatpak_transaction_set_no_interaction(t, TRUE);
    g_signal_connect(t, "ready", G_CALLBACK(ready), &w);
    g_signal_connect(t, "new-operation", G_CALLBACK(begun), &w);
    g_signal_connect(t, "operation-done", G_CALLBACK(ended), &w);
    gboolean good = flatpak_transaction_is_empty(t) || flatpak_transaction_run(t, cancel, error);
    g_free(w.what);
    return good;
}
/// Parts that no app needs any more.
static void tidy(FlatpakInstallation *here) {
    flatpak_installation_drop_caches(here, cancel, NULL);
    g_autoptr(GPtrArray) unused = flatpak_installation_list_unused_refs(here, NULL, cancel, NULL);
    if (!unused || !unused->len) return;
    g_autoptr(FlatpakTransaction) t = flatpak_transaction_new_for_installation(here, cancel, NULL);
    if (!t) return;
    for (guint i = 0; i < unused->len; i++) { g_autofree char *full = flatpak_ref_format_ref(unused->pdata[i]); flatpak_transaction_add_uninstall(t, full, NULL); }
    flatpak_transaction_set_no_interaction(t, TRUE);
    flatpak_transaction_run(t, cancel, NULL);
}
static int change(FlatpakInstallation *here, const char *what, char **refs) {
    g_autoptr(GError) error = NULL;
    gboolean installs = !strcmp(what, "install"), removes = !strcmp(what, "remove");
    if (installs && !know_store(here, &error)) return failed(error);
    g_autoptr(FlatpakTransaction) t = flatpak_transaction_new_for_installation(here, cancel, &error);
    if (!t) return failed(error);
    g_autoptr(GPtrArray) all = NULL;
    if (!*refs && !installs && !removes && !(all = flatpak_installation_list_installed_refs_for_update(here, cancel, &error))) return failed(error);
    for (guint i = 0; all && i < all->len; i++) {
        g_autofree char *full = flatpak_ref_format_ref(all->pdata[i]);
        if (!flatpak_transaction_add_update(t, full, NULL, NULL, &error)) return failed(error);
    }
    for (; *refs; refs++) {
        // Only whole names of apps: nothing from a file or another store.
        g_autoptr(FlatpakRef) ref = flatpak_ref_parse(*refs, &error);
        if (!ref) return failed(error);
        if (flatpak_ref_get_kind(ref) != FLATPAK_REF_KIND_APP) { g_set_error(&error, G_IO_ERROR, G_IO_ERROR_INVALID_ARGUMENT, "%s is no app.", *refs); return failed(error); }
        gboolean good = installs ? flatpak_transaction_add_install(t, store, *refs, NULL, &error) : removes ? flatpak_transaction_add_uninstall(t, *refs, &error) : flatpak_transaction_add_update(t, *refs, NULL, NULL, &error);
        if (!good) return failed(error);
    }
    if (!run(t, &error)) return failed(error);
    tidy(here);
    puts("done");
    return 0;
}

int main(int count, char **words) {
    // Whoever reads this wants each line at once.
    setvbuf(stdout, NULL, _IOLBF, 0);
    cancel = g_cancellable_new();
    static sigset_t ends;
    sigemptyset(&ends); sigaddset(&ends, SIGTERM); sigaddset(&ends, SIGINT);
    pthread_sigmask(SIG_BLOCK, &ends, NULL);
    pthread_t waits;
    pthread_create(&waits, NULL, wait_for_end, &ends);
    g_autoptr(GError) error = NULL;
    const char *what = count > 1 ? words[1] : "";
    g_autoptr(FlatpakInstallation) here = flatpak_installation_new_user(cancel, &error);
    if (!here) return failed(error);
    if (!strcmp(what, "installed")) return installed(here);
    if (!strcmp(what, "look")) return look(here);
    if (!strcmp(what, "updates")) return updates(here);
    if (!strcmp(what, "facts") && count == 3) return facts(here, words[2]);
    if (((!strcmp(what, "install") || !strcmp(what, "remove")) && count > 2) || !strcmp(what, "update")) return change(here, what, words + 2);
    if (!strcmp(what, "automatic")) {
        // Nobody asked just now, so a connection that costs money is left alone.
        if (g_network_monitor_get_network_metered(g_network_monitor_get_default())) { puts("done"); return 0; }
        return change(here, "update", words + count);
    }
    fprintf(stderr, "larkspur-apps installed | look | updates | facts REF | install REF... | remove REF... | update [REF...] | automatic\n");
    return 2;
}
