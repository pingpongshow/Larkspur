#include "caudio.h"

#include <pulse/pulseaudio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <unistd.h>

enum { MOST = 32 };

typedef struct {
    ca_device now[MOST], next[MOST];
    uint8_t channels[MOST], next_channels[MOST];
    int count, next_count;
    bool reading, again;
} list;

static pa_threaded_mainloop *loop;
static pa_context *context;
static int changed = -1;
static bool connected;
static list lists[2]; // Outputs, inputs.
static char defaults[2][256];
static int recording, next_recording;

static void connect_context(void);
static void read_list(bool input);

static void tell(void) {
    uint64_t one = 1;
    if (write(changed, &one, sizeof one) < 0) {} // Full only if it is waiting anyway.
}

static void copy(char *to, size_t size, const char *from) {
    snprintf(to, size, "%s", from ? from : "");
}

// What people see and hear, from what the driver says.
static const char *kind_of(pa_proplist *p, const char *port, uint32_t port_type) {
    const char *bus = pa_proplist_gets(p, PA_PROP_DEVICE_BUS), *form = pa_proplist_gets(p, PA_PROP_DEVICE_FORM_FACTOR);
    if (bus && !strcmp(bus, "bluetooth")) return form && !strcmp(form, "speaker") ? "speaker" : "headphones";
    switch (port_type) {
    case PA_DEVICE_PORT_TYPE_SPEAKER: return "speaker";
    case PA_DEVICE_PORT_TYPE_HEADPHONES: case PA_DEVICE_PORT_TYPE_HEADSET: case PA_DEVICE_PORT_TYPE_EARPIECE: return "headphones";
    case PA_DEVICE_PORT_TYPE_HDMI: case PA_DEVICE_PORT_TYPE_TV: return "display";
    case PA_DEVICE_PORT_TYPE_MIC: return "microphone";
    default: break;
    }
    if (port && strstr(port, "hdmi")) return "display";
    if (port && strstr(port, "headphone")) return "headphones";
    if (bus && !strcmp(bus, "usb")) return "usb";
    return "speaker";
}

// What somebody would call it. Drivers name the chip, such as "Raven/Raven2 HDMI/DP Audio
// Controller Digital Stereo (HDMI 2)", which nobody has ever seen. Of what is built in, the
// socket says more, and of a display its own name. Devices with a plug have a name of their own.
static const char *title_of(pa_proplist *p, bool input, const char *name, const char *description, const char *port, const char *port_title, uint32_t port_type) {
    const char *form = pa_proplist_gets(p, PA_PROP_DEVICE_FORM_FACTOR), *nick = pa_proplist_gets(p, "node.nick");
    const char *usual = description && *description ? description : nick && *nick ? nick : name;
    bool inside = (form && !strcmp(form, "internal")) || strstr(name, "put.pci-") || strstr(name, "put.platform-");
    if (!inside) return usual;
    if (port_type == PA_DEVICE_PORT_TYPE_HDMI || (port && strstr(port, "hdmi")))
        return nick && *nick && !strstr(nick, "HDMI") && !strstr(nick, "Generic") ? nick : port_title && *port_title ? port_title : "Display";
    if (port_title && *port_title) return port_title;
    if (strstr(name, "analog")) return input ? "Microphone" : "Speakers";
    return usual;
}

static void add(list *l, bool input, uint32_t index, const char *name, const char *description, pa_proplist *p,
                const pa_cvolume *volume, bool muted, const char *port, const char *port_title, uint32_t port_type) {
    if (l->next_count == MOST) return;
    l->next_channels[l->next_count] = volume->channels;
    ca_device *d = &l->next[l->next_count++];
    memset(d, 0, sizeof *d);
    d->index = index;
    copy(d->name, sizeof d->name, name);
    const char *title = title_of(p, input, name, description, port, port_title, port_type);
    for (ca_device *other = l->next; other < d; other++) if (!strcmp(other->title, title) && description && *description) { title = description; break; }
    copy(d->title, sizeof d->title, title);
    copy(d->kind, sizeof d->kind, input && !port_type ? "microphone" : kind_of(p, port, port_type));
    d->volume = (double)pa_cvolume_max(volume) / PA_VOLUME_NORM;
    d->muted = muted;
}

static void finish(bool input) {
    list *l = &lists[input];
    l->reading = false;
    memcpy(l->now, l->next, sizeof l->now);
    memcpy(l->channels, l->next_channels, sizeof l->channels);
    l->count = l->next_count;
    tell();
    if (l->again) { l->again = false; read_list(input); }
}

static void sink(pa_context *c, const pa_sink_info *i, int end, void *data) {
    (void)c; (void)data;
    if (end) return finish(false);
    add(&lists[0], false, i->index, i->name, i->description, i->proplist, &i->volume, i->mute,
        i->active_port ? i->active_port->name : NULL, i->active_port ? i->active_port->description : NULL, i->active_port ? i->active_port->type : 0);
}

static void source(pa_context *c, const pa_source_info *i, int end, void *data) {
    (void)c; (void)data;
    if (end) return finish(true);
    if (i->monitor_of_sink != PA_INVALID_INDEX) return; // Not a microphone.
    add(&lists[1], true, i->index, i->name, i->description, i->proplist, &i->volume, i->mute,
        i->active_port ? i->active_port->name : NULL, i->active_port ? i->active_port->description : NULL, i->active_port ? i->active_port->type : 0);
}

static void done(pa_operation *o) { if (o) pa_operation_unref(o); }

static void read_list(bool input) {
    list *l = &lists[input];
    // Changes come in bursts, such as while a slider moves.
    if (l->reading) { l->again = true; return; }
    l->reading = true;
    l->next_count = 0;
    pa_operation *o = input ? pa_context_get_source_info_list(context, source, NULL) : pa_context_get_sink_info_list(context, sink, NULL);
    if (!o) l->reading = false;
    done(o);
}

static void server(pa_context *c, const pa_server_info *i, void *data) {
    (void)c; (void)data;
    if (!i) return;
    copy(defaults[0], sizeof defaults[0], i->default_sink_name);
    copy(defaults[1], sizeof defaults[1], i->default_source_name);
    tell();
}

static void recorder(pa_context *c, const pa_source_output_info *i, int end, void *data) {
    (void)c; (void)data;
    if (end) { recording = next_recording; tell(); return; }
    // Level meters only look.
    const char *name = pa_proplist_gets(i->proplist, PA_PROP_APPLICATION_ID);
    if (!i->corked && !(name && strstr(name, "pavucontrol"))) next_recording++;
}
static void read_recorders(void) {
    next_recording = 0;
    done(pa_context_get_source_output_info_list(context, recorder, NULL));
}

static void event(pa_context *c, pa_subscription_event_type_t type, uint32_t index, void *data) {
    (void)index; (void)data;
    switch (type & PA_SUBSCRIPTION_EVENT_FACILITY_MASK) {
    case PA_SUBSCRIPTION_EVENT_SINK: read_list(false); break;
    case PA_SUBSCRIPTION_EVENT_SOURCE: read_list(true); break;
    case PA_SUBSCRIPTION_EVENT_SOURCE_OUTPUT: read_recorders(); break;
    case PA_SUBSCRIPTION_EVENT_SERVER: done(pa_context_get_server_info(c, server, NULL)); break;
    default: break;
    }
}

static pa_time_event *next_try;

static void again(pa_mainloop_api *api, pa_time_event *e, const struct timeval *t, void *data) {
    (void)t; (void)data;
    api->time_free(e);
    next_try = NULL;
    connect_context();
}

static void retry(void) {
    if (context) {
        pa_context_set_state_callback(context, NULL, NULL);
        pa_context_unref(context);
        context = NULL;
    }
    connected = false;
    for (int i = 0; i < 2; i++) { lists[i].count = 0; lists[i].reading = lists[i].again = false; }
    recording = 0;
    tell();
    // A failure may be told twice, by what connecting returns and by the state. With two tries
    // for each one, there would be twice as many every time.
    if (next_try) return;
    struct timeval when;
    pa_gettimeofday(&when);
    pa_timeval_add(&when, 2 * PA_USEC_PER_SEC);
    pa_mainloop_api *api = pa_threaded_mainloop_get_api(loop);
    next_try = api->time_new(api, &when, again, NULL);
}

static void state(pa_context *c, void *data) {
    (void)data;
    switch (pa_context_get_state(c)) {
    case PA_CONTEXT_READY:
        connected = true;
        pa_context_set_subscribe_callback(c, event, NULL);
        done(pa_context_subscribe(c, PA_SUBSCRIPTION_MASK_SINK | PA_SUBSCRIPTION_MASK_SOURCE | PA_SUBSCRIPTION_MASK_SERVER
                                     | PA_SUBSCRIPTION_MASK_SOURCE_OUTPUT, NULL, NULL));
        done(pa_context_get_server_info(c, server, NULL));
        read_list(false);
        read_list(true);
        read_recorders();
        break;
    case PA_CONTEXT_FAILED: case PA_CONTEXT_TERMINATED: retry(); break;
    default: break;
    }
}

static void connect_context(void) {
    context = pa_context_new(pa_threaded_mainloop_get_api(loop), "Larkspur");
    if (!context) return;
    pa_context_set_state_callback(context, state, NULL);
    // Starting the server is for systemd to do.
    if (pa_context_connect(context, NULL, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0) retry();
}

int ca_start(void) {
    if (loop) return changed;
    changed = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
    loop = pa_threaded_mainloop_new();
    if (changed < 0 || !loop) return -1;
    pa_threaded_mainloop_set_name(loop, "sound server");
    pa_threaded_mainloop_lock(loop);
    connect_context();
    pa_threaded_mainloop_unlock(loop);
    return pa_threaded_mainloop_start(loop) < 0 ? -1 : changed;
}

void ca_seen(void) {
    uint64_t count;
    if (read(changed, &count, sizeof count) < 0) {}
}

#define LOCKED(...) do { if (!loop) break; pa_threaded_mainloop_lock(loop); __VA_ARGS__; pa_threaded_mainloop_unlock(loop); } while (0)

bool ca_is_connected(void) { bool is = false; LOCKED(is = connected); return is; }
bool ca_is_recording(void) { bool is = false; LOCKED(is = recording > 0); return is; }

int ca_devices(bool input, ca_device *out, int most) {
    int count = 0;
    LOCKED(
        list *l = &lists[input];
        count = l->count;
        for (int i = 0; i < count && i < most; i++) {
            out[i] = l->now[i];
            out[i].is_default = !strcmp(out[i].name, defaults[input]);
        }
    );
    return count;
}

void ca_set_volume(bool input, uint32_t index, double volume) {
    LOCKED(
        list *l = &lists[input];
        if (connected) for (int i = 0; i < l->count; i++) if (l->now[i].index == index) {
            pa_cvolume v;
            pa_cvolume_set(&v, l->channels[i] ? l->channels[i] : 2, (pa_volume_t)(volume * PA_VOLUME_NORM + 0.5));
            // So that the next step starts from here, not from what was before.
            l->now[i].volume = volume;
            done(input ? pa_context_set_source_volume_by_index(context, index, &v, NULL, NULL)
                       : pa_context_set_sink_volume_by_index(context, index, &v, NULL, NULL));
        }
    );
}

void ca_set_muted(bool input, uint32_t index, bool muted) {
    LOCKED(
        list *l = &lists[input];
        for (int i = 0; i < l->count; i++) if (l->now[i].index == index) l->now[i].muted = muted;
        if (connected) done(input ? pa_context_set_source_mute_by_index(context, index, muted, NULL, NULL)
                                  : pa_context_set_sink_mute_by_index(context, index, muted, NULL, NULL));
    );
}

void ca_set_default(bool input, const char *name) {
    LOCKED(if (connected) done(input ? pa_context_set_default_source(context, name, NULL, NULL) : pa_context_set_default_sink(context, name, NULL, NULL)));
}
