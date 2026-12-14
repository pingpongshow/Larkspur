#include "output.h"

#include <algorithm>

struct Hold {
    pa_threaded_mainloop *loop;
    explicit Hold(pa_threaded_mainloop *l) : loop(l) { pa_threaded_mainloop_lock(l); }
    ~Hold() { pa_threaded_mainloop_unlock(loop); }
};
static void start(pa_operation *o) { if (o) pa_operation_unref(o); }
static pa_cvolume both(double volume) {
    pa_cvolume v;
    pa_cvolume_set(&v, 2, pa_volume_t(volume * PA_VOLUME_NORM));
    return v;
}

pa_buffer_attr Output::attributes(bool is_quick) {
    const uint32_t second = 48000 * 8;
    pa_buffer_attr a;
    a.maxlength = uint32_t(-1), a.fragsize = uint32_t(-1);
    // Music comes in large pieces, so that the computer can rest in between.
    a.tlength = is_quick ? second / 8 : second * 3 / 2, a.minreq = is_quick ? second / 40 : second / 2, a.prebuf = second / 20;
    return a;
}
template <class F> bool Output::with(F f) {
    std::lock_guard g(gate);
    if (!parts.loop) return false;
    Hold h(parts.loop);
    if (pa_context_get_state(parts.context) != PA_CONTEXT_READY || pa_stream_get_state(parts.stream) != PA_STREAM_READY) return false;
    return f(parts.stream);
}

bool Output::open(bool is_film) {
    const bool works = with([&](pa_stream *s) {
        if (is_film == is_quick) return true;
        is_quick = is_film;
        const pa_buffer_attr a = attributes(is_quick);
        start(pa_stream_set_buffer_attr(s, &a, nullptr, nullptr));
        return true;
    });
    if (works) return true;
    Parts old, fresh;
    double loud;
    { std::lock_guard g(gate); std::swap(old, parts), is_quick = is_film, loud = volume; }
    free(old);
    fresh.loop = pa_threaded_mainloop_new();
    if (!fresh.loop || pa_threaded_mainloop_start(fresh.loop) < 0) { free(fresh); return false; }
    bool good = false;
    {
        Hold h(fresh.loop);
        pa_proplist *about = pa_proplist_new();
        pa_proplist_sets(about, PA_PROP_APPLICATION_NAME, name.c_str());
        pa_proplist_sets(about, PA_PROP_MEDIA_ROLE, is_film ? "video" : "music");
        fresh.context = pa_context_new_with_proplist(pa_threaded_mainloop_get_api(fresh.loop), name.c_str(), about);
        const auto ready = [&](auto state, auto wanted, auto is_good) {
            for (;;) {
                const auto now = state();
                if (now == wanted) return true;
                if (!is_good(now)) return false;
                pa_threaded_mainloop_wait(fresh.loop);
            }
        };
        pa_context_set_state_callback(fresh.context, [](pa_context *, void *l) { pa_threaded_mainloop_signal(static_cast<pa_threaded_mainloop *>(l), 0); }, fresh.loop);
        good = pa_context_connect(fresh.context, nullptr, PA_CONTEXT_NOFLAGS, nullptr) >= 0 &&
               ready([&] { return pa_context_get_state(fresh.context); }, PA_CONTEXT_READY, [](pa_context_state_t s) { return PA_CONTEXT_IS_GOOD(s); });
        if (good) {
            const pa_sample_spec spec{PA_SAMPLE_FLOAT32LE, 48000, 2};
            fresh.stream = pa_stream_new_with_proplist(fresh.context, name.c_str(), &spec, nullptr, about);
            pa_stream_set_state_callback(fresh.stream, [](pa_stream *, void *l) { pa_threaded_mainloop_signal(static_cast<pa_threaded_mainloop *>(l), 0); }, fresh.loop);
            pa_stream_set_write_callback(fresh.stream, [](pa_stream *, size_t, void *s) { static_cast<Signal *>(s)->raise(); }, &signal);
            const pa_buffer_attr a = attributes(is_film);
            const auto flags = pa_stream_flags_t(PA_STREAM_ADJUST_LATENCY | PA_STREAM_AUTO_TIMING_UPDATE | PA_STREAM_INTERPOLATE_TIMING);
            const pa_cvolume v = both(loud);
            good = pa_stream_connect_playback(fresh.stream, nullptr, &a, flags, &v, nullptr) >= 0 &&
                   ready([&] { return pa_stream_get_state(fresh.stream); }, PA_STREAM_READY, [](pa_stream_state_t s) { return PA_STREAM_IS_GOOD(s); });
        }
        pa_proplist_free(about);
    }
    if (!good) { free(fresh); return false; }
    bool paused;
    { std::lock_guard g(gate); parts = fresh, paused = is_paused, loud = volume; }
    // It may have been changed meanwhile.
    pause(paused), set_volume(loud);
    return true;
}
void Output::free(Parts &p) {
    if (!p.loop) return;
    {
        Hold h(p.loop);
        if (p.stream) pa_stream_set_state_callback(p.stream, nullptr, nullptr), pa_stream_set_write_callback(p.stream, nullptr, nullptr), pa_stream_disconnect(p.stream), pa_stream_unref(p.stream);
        if (p.context) pa_context_set_state_callback(p.context, nullptr, nullptr), pa_context_disconnect(p.context), pa_context_unref(p.context);
    }
    pa_threaded_mainloop_stop(p.loop);
    pa_threaded_mainloop_free(p.loop);
    p = {};
}
long Output::write(const float *samples, size_t count) {
    long took = -1;
    with([&](pa_stream *s) {
        const size_t room = pa_stream_writable_size(s);
        if (room == size_t(-1)) return false;
        const size_t now = std::min(count, room / 8);
        if (!now || pa_stream_write(s, samples, now * 8, nullptr, 0, PA_SEEK_RELATIVE) >= 0) took = long(now);
        return true;
    });
    return took;
}
double Output::latency() {
    double seconds = is_quick ? 0.1 : 1;
    with([&](pa_stream *s) {
        pa_usec_t value = 0;
        int is_negative = 0;
        if (pa_stream_get_latency(s, &value, &is_negative) >= 0) seconds = is_negative ? 0 : double(value) / 1e6;
        return true;
    });
    return seconds;
}
void Output::pause(bool on) {
    { std::lock_guard g(gate); is_paused = on; }
    with([&](pa_stream *s) { start(pa_stream_cork(s, on, nullptr, nullptr)); return true; });
}
void Output::flush() { with([](pa_stream *s) { start(pa_stream_flush(s, nullptr, nullptr)); return true; }); }
void Output::finish() { with([](pa_stream *s) { start(pa_stream_trigger(s, nullptr, nullptr)); return true; }); }
void Output::set_volume(double v) {
    v = std::clamp(v, 0., 1.);
    { std::lock_guard g(gate); volume = v; }
    with([&](pa_stream *s) {
        const pa_cvolume c = both(v);
        start(pa_context_set_sink_input_volume(pa_stream_get_context(s), pa_stream_get_index(s), &c, nullptr, nullptr));
        return true;
    });
}
