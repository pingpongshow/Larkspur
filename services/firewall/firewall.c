// larkspur-firewall: keeps out of this computer what nobody asked for.
//
// Settings changes it, after polkit has asked for an administrator:
//   org.larkspur.Firewall1.Set(b on, b block_all, b stealth, b remote_login)
// with the properties On, BlockAll, Stealth and RemoteLogin (all b).
//
// On, only answers to what this computer started come in, and what Larkspur
// offers: finding printers and other computers (mDNS), and remote login (SSH)
// where that is allowed. Block all lets in nothing but answers. Stealth does not
// answer pings either. The rules are one nftables table of our own, which
// libnftables puts in at once or not at all; other tables are left alone.
//
// It runs as a user of its own with nothing but CAP_NET_ADMIN, and keeps the
// choices in its state folder, from which they come back at every start.
#include <errno.h>
#include <stddef.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <nftables/libnftables.h>
#include <systemd/sd-bus.h>
#include <systemd/sd-daemon.h>
#include <systemd/sd-event.h>

#define NAME "org.larkspur.Firewall1"
#define PATH "/org/larkspur/Firewall1"
#define ACTION "org.larkspur.firewall.change"

struct choices { bool on, block_all, stealth, remote_login; };

static struct choices now;
static sd_bus *bus;
static const char *state_file;

// The rules for these choices; none at all when it is off.
static int rules(const struct choices *c, char *out, size_t size) {
    int n = snprintf(out, size, "table inet larkspur_firewall\ndelete table inet larkspur_firewall\n");
    if (!c->on) return n;
    n += snprintf(out + n, size - n,
        "table inet larkspur_firewall {\n"
        "  chain input {\n"
        "    type filter hook input priority filter; policy drop;\n"
        "    iif \"lo\" accept\n"
        "    ct state established,related accept\n"
        "    ct state invalid drop\n"
        // Without these, IPv6 does not work at all; errors tell connections what went wrong.
        "    icmpv6 type { nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert, nd-redirect, mld-listener-query, packet-too-big, time-exceeded, parameter-problem, destination-unreachable } accept\n"
        "    icmp type { destination-unreachable, time-exceeded, parameter-problem } accept\n"
        // The answer of a DHCPv6 server comes from the next room.
        "    ip6 saddr fe80::/10 udp dport 546 accept\n");
    if (!c->stealth)
        n += snprintf(out + n, size - n,
            "    icmp type echo-request limit rate 5/second accept\n"
            "    icmpv6 type echo-request limit rate 5/second accept\n");
    if (!c->block_all) {
        n += snprintf(out + n, size - n, "    udp dport 5353 accept\n");
        if (c->remote_login) n += snprintf(out + n, size - n, "    tcp dport 22 accept\n");
    }
    // Others learn that nothing is there, unless the computer should not be seen.
    if (!c->stealth)
        n += snprintf(out + n, size - n, "    meta l4proto tcp reject with tcp reset\n    reject\n");
    n += snprintf(out + n, size - n, "  }\n}\n");
    return n;
}

static int apply(const struct choices *c) {
    char text[4096];
    if (rules(c, text, sizeof text) >= (int)sizeof text) return -E2BIG;
    struct nft_ctx *nft = nft_ctx_new(NFT_CTX_DEFAULT);
    if (!nft) return -ENOMEM;
    nft_ctx_buffer_error(nft);
    int r = nft_run_cmd_from_buffer(nft, text);
    if (r != 0) fprintf(stderr, "larkspur-firewall: the rules were not taken: %s\n", nft_ctx_get_error_buffer(nft));
    nft_ctx_free(nft);
    return r == 0 ? 0 : -EINVAL;
}

static void load(void) {
    FILE *f = fopen(state_file, "r");
    if (!f) return;
    int on = 0, block = 0, stealth = 0, ssh = 0;
    if (fscanf(f, "on=%d block_all=%d stealth=%d remote_login=%d", &on, &block, &stealth, &ssh) == 4)
        now = (struct choices){on == 1, block == 1, stealth == 1, ssh == 1};
    fclose(f);
}

static int save(const struct choices *c) {
    char path[512];
    snprintf(path, sizeof path, "%s.new", state_file);
    FILE *f = fopen(path, "w");
    if (!f) return -errno;
    fprintf(f, "on=%d block_all=%d stealth=%d remote_login=%d\n", c->on, c->block_all, c->stealth, c->remote_login);
    if (fflush(f) != 0 || fsync(fileno(f)) != 0) { fclose(f); return -errno; }
    fclose(f);
    return rename(path, state_file) < 0 ? -errno : 0;
}

// A change waits for polkit, which may ask for a password first.
struct pending { sd_bus_message *call; struct choices wanted; };

static int on_authorized(sd_bus_message *reply, void *data, sd_bus_error *ignored) {
    (void)ignored;
    struct pending *p = data;
    int authorized = 0, challenge = 0, r;
    if (sd_bus_message_is_method_error(reply, NULL)) {
        r = sd_bus_reply_method_errorf(p->call, SD_BUS_ERROR_ACCESS_DENIED, "%s", sd_bus_message_get_error(reply)->message);
        goto done;
    }
    r = sd_bus_message_enter_container(reply, 'r', "bba{ss}");
    if (r >= 0) r = sd_bus_message_read(reply, "bb", &authorized, &challenge);
    if (r < 0 || !authorized) {
        r = sd_bus_reply_method_errorf(p->call, SD_BUS_ERROR_ACCESS_DENIED, "Only an administrator can change the firewall.");
        goto done;
    }
    r = apply(&p->wanted);
    if (r < 0) { r = sd_bus_reply_method_errorf(p->call, SD_BUS_ERROR_FAILED, "The rules could not be put in place."); goto done; }
    if (save(&p->wanted) < 0) fprintf(stderr, "larkspur-firewall: cannot keep the choices: %s\n", strerror(errno));
    now = p->wanted;
    sd_bus_emit_properties_changed(bus, PATH, NAME, "On", "BlockAll", "Stealth", "RemoteLogin", NULL);
    r = sd_bus_reply_method_return(p->call, NULL);
done:
    sd_bus_message_unref(p->call);
    free(p);
    return r;
}

static int method_set(sd_bus_message *m, void *data, sd_bus_error *error) {
    (void)data;
    int on, block, stealth, ssh;
    int r = sd_bus_message_read(m, "bbbb", &on, &block, &stealth, &ssh);
    if (r < 0) return r;
    struct pending *p = calloc(1, sizeof *p);
    if (!p) return -ENOMEM;
    p->call = sd_bus_message_ref(m);
    p->wanted = (struct choices){on, block, stealth, ssh};
    sd_bus_message *ask = NULL;
    r = sd_bus_message_new_method_call(bus, &ask, "org.freedesktop.PolicyKit1", "/org/freedesktop/PolicyKit1/Authority",
                                       "org.freedesktop.PolicyKit1.Authority", "CheckAuthorization");
    if (r >= 0) r = sd_bus_message_append(ask, "(sa{sv})s", "system-bus-name", 1, "name", "s", sd_bus_message_get_sender(m), ACTION);
    if (r >= 0) r = sd_bus_message_append(ask, "a{ss}us", 0, 1 /* the user may be asked */, "");
    // Somebody may take a while to type a password.
    if (r >= 0) r = sd_bus_call_async(bus, NULL, ask, on_authorized, p, 300 * 1000000ULL);
    sd_bus_message_unref(ask);
    if (r < 0) {
        sd_bus_message_unref(p->call);
        free(p);
        return sd_bus_error_set_errno(error, r);
    }
    return 1;
}

static int get_bool(sd_bus *b, const char *path, const char *interface, const char *property, sd_bus_message *reply, void *data, sd_bus_error *error) {
    (void)b; (void)path; (void)interface; (void)property; (void)error;
    return sd_bus_message_append(reply, "b", *(bool *)data);
}

static const sd_bus_vtable vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_METHOD_WITH_ARGS("Set", SD_BUS_ARGS("b", on, "b", block_all, "b", stealth, "b", remote_login), SD_BUS_NO_RESULT, method_set, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_PROPERTY("On", "b", get_bool, offsetof(struct choices, on), SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
    SD_BUS_PROPERTY("BlockAll", "b", get_bool, offsetof(struct choices, block_all), SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
    SD_BUS_PROPERTY("Stealth", "b", get_bool, offsetof(struct choices, stealth), SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
    SD_BUS_PROPERTY("RemoteLogin", "b", get_bool, offsetof(struct choices, remote_login), SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
    SD_BUS_VTABLE_END,
};

int main(void) {
    const char *folder = getenv("STATE_DIRECTORY");
    static char file[512];
    snprintf(file, sizeof file, "%s/choices", folder ? folder : "/var/lib/larkspur-firewall");
    state_file = file;
    load();
    // What was chosen holds from the start, before anybody logs in.
    if (apply(&now) < 0) fprintf(stderr, "larkspur-firewall: the computer is not protected as chosen\n");

    sd_event *loop = NULL;
    int r = sd_event_default(&loop);
    if (r >= 0) r = sd_bus_open_system(&bus);
    if (r >= 0) r = sd_bus_attach_event(bus, loop, 0);
    if (r >= 0) r = sd_bus_add_object_vtable(bus, NULL, PATH, NAME, vtable, &now);
    if (r >= 0) r = sd_bus_request_name(bus, NAME, 0);
    if (r < 0) { fprintf(stderr, "larkspur-firewall: %s\n", strerror(-r)); return 1; }
    sd_notify(0, "READY=1");
    r = sd_event_loop(loop);
    sd_bus_flush_close_unref(bus);
    sd_event_unref(loop);
    return r < 0 ? 1 : 0;
}
