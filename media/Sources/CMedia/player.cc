#include <sys/eventfd.h>
#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <thread>

#include "equalizer.h"
#include "output.h"
#include "source.h"

using Source = std::shared_ptr<cm_source>;
static double monotonic() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

/* The time in the film runs by the clock of the computer, which is nudged to
 * what is heard. So pictures come evenly, though the sound comes in pieces. */
struct cm_player {
    std::mutex m;
    Signal signal;
    Output output;
    std::thread thread;
    int fd;
    bool quit = false;

    /// What is heard and seen, and what is read now: the same, except while the
    /// end of one is still to be heard.
    Source heard, fed, next;
    bool wants_to_play = false, is_running = false, has_ended = false, is_silent = false;
    bool is_first = true;    // The next picture is shown whatever the time is.
    bool is_stepped = false; // The sound is somewhere else.
    double at = 0, since = 0, rate = 1;
    double written = 0;      // The time in `fed` up to which the speakers have it.
    bool is_sound_over = false;
    double over_at = -1;     // When the last of it is heard.
    double switch_in = -1;   // The same for `heard`, when another one follows. Measured like `since`.
    uint64_t jump = 1;       // Counts everything that makes what was read useless.
    double frame_time = 0, volume = 1;
    Equalizer::Setting equalizer; // Read by the thread for sound when it changes.
    uint64_t equalizer_version = 0;

    explicit cm_player(const char *name) : output(name, signal), fd(eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK)) { thread = std::thread([this] { run(); }); }
    ~cm_player() {
        { std::lock_guard l(m); quit = true; }
        signal.raise();
        thread.join();
        heard.reset(), fed.reset(), next.reset();
        close(fd);
    }
    void news() const { const uint64_t one = 1; (void)!write(fd, &one, sizeof one); }

    double position(double now) const {
        double p = is_running ? at + (now - since) * rate : at;
        if (heard && heard->about.duration > 0 && switch_in < 0) p = std::min(p, std::max(at, heard->about.duration));
        return std::max(0., p);
    }
    void hold(double now) { if (is_running) at = position(now), is_running = false; }
    void go(double now) { since = now, is_running = true, has_ended = false; }
    bool has_sound(const Source &s) const { if (!s) return false; std::lock_guard l(s->m); return s->audio_index >= 0; }

    /* Everything from here on comes from another place. */
    void begin(double to) {
        jump++, at = to, is_running = false, has_ended = false, is_first = true, is_stepped = false, is_sound_over = false, over_at = -1, written = to;
        if (switch_in >= 0) {
            // It was read already, but not heard. It waits for its turn again.
            switch_in = -1;
            if (!next && fed != heard) next = fed, next->seek(0);
            fed = heard;
        }
        output.flush();
    }
    void run();
};

void cm_player::run() {
    std::vector<float> samples;
    size_t done = 0;
    double time = 0;
    uint64_t mine = 0, tuned = 0;
    Equalizer eq;
    bool is_open = false;
    double retry = 0;
    for (;;) {
        Source source;
        double speed, loud;
        Source gone; // So that it ends while nothing is locked.
        {
            std::unique_lock l(m);
            if (quit) return;
            const double now = monotonic();
            if (mine != jump) samples.clear(), done = 0, mine = jump, eq.reset();
            if (tuned != equalizer_version) eq.set(equalizer), tuned = equalizer_version;
            if (switch_in >= 0 && is_running && now >= switch_in) {
                gone = std::move(heard), heard = fed;
                at = (now - switch_in) * rate, since = now, switch_in = -1, is_first = true, frame_time = 0;
                l.unlock();
                news();
                continue;
            }
            if (over_at >= 0 && is_running && now >= over_at && !has_ended && !(heard && heard->video)) {
                if (heard && heard->about.duration > 0) at = heard->about.duration; else at = position(now);
                is_running = false, has_ended = true, wants_to_play = false;
                l.unlock();
                output.pause(true);
                news();
                continue;
            }
            double wait = -1;
            if (is_running) for (double t : {switch_in, over_at}) if (t >= 0) wait = wait < 0 ? t - now : std::min(wait, t - now);
            if (!wants_to_play || !fed || is_sound_over || has_ended) { l.unlock(); signal.wait(wait < 0 ? -1 : wait + 0.002); continue; }
            source = fed, speed = rate, loud = volume;
        }
        if (!has_sound(source)) {
            // The pictures have the time for themselves, from the first one on.
            if (!source->can_begin()) { signal.wait(); continue; }
            std::lock_guard l(m);
            if (mine != jump) continue;
            if (!is_running) go(monotonic()), news();
            is_sound_over = true;
            continue;
        }
        if (!is_open || done < samples.size()) {
            if (!is_open && monotonic() >= retry) {
                output.set_volume(loud);
                is_open = output.open(source->video);
                retry = monotonic() + 5;
                std::lock_guard l(m);
                is_silent = !is_open;
            }
        }
        if (done >= samples.size()) {
            const Pull got = source->pull(samples, time, speed);
            done = 0;
            if (got == Pull::data) eq.apply(samples.data(), samples.size() / 2);
            if (got == Pull::need) {
                samples.clear();
                double wait = -1;
                {
                    // The speakers have run dry: the time stands still until there is more.
                    std::lock_guard l(m);
                    const double now = monotonic();
                    if (is_running && switch_in < 0 && mine == jump) {
                        const double left = (written - position(now)) / rate;
                        if (left <= 0.005) { hold(now); news(); } else wait = left;
                    }
                }
                signal.wait(wait);
                continue;
            }
            if (got == Pull::end) {
                samples.clear();
                std::unique_lock l(m);
                if (mine != jump) continue;
                const double now = monotonic(), left = is_silent ? std::max(0., (written - position(now)) / rate) : output.latency();
                if (next && switch_in < 0 && !fed->video) {
                    switch_in = now + left;
                    fed = std::move(next), next = nullptr, written = 0;
                    if (!is_running) go(now);
                    Source follower = fed;
                    l.unlock();
                    follower->start(0, &signal, fd);
                    continue;
                }
                is_sound_over = true, over_at = now + left;
                // The pictures may go on without.
                if (!is_running) go(now);
                l.unlock();
                output.finish();
                news();
                continue;
            }
        }
        if (!source->can_begin()) { signal.wait(); continue; }
        bool is_full = false;
        {
            std::lock_guard l(m);
            if (mine != jump || !wants_to_play) continue;
            const size_t count = samples.size() / 2 - done / 2;
            const double now = monotonic();
            long took = is_open ? output.write(samples.data() + done, count) : 0;
            if (took < 0) is_open = false, is_silent = true, took = 0, retry = now + 1;
            if (!is_open) {
                // Nobody hears it, but the film goes on.
                const double ahead = is_running ? (time + double(done / 2) / kRate * speed - position(now)) / speed : 0;
                if (ahead < 0.2) took = long(count); else is_full = true;
            }
            done += size_t(took) * 2;
            if (took > 0) {
                const double before = written;
                written = time + double(done / 2) / kRate * speed;
                const double late = is_open ? output.latency() : 0;
                const bool was_running = is_running;
                if (!is_running && switch_in < 0) {
                    // Negative while the first of it is on its way.
                    at = std::min(written, std::max(at, before)), since = now + std::max(0., late - double(took) / kRate), is_running = true, has_ended = false;
                    if (!was_running) news();
                } else if (is_open) {
                    const double is = written - late * speed;
                    if (switch_in >= 0) switch_in += std::clamp((now + (0 - is) / speed) - switch_in, -0.05, 0.05) * 0.2;
                    else {
                        const double off = is - (at + (now - since) * speed);
                        if (std::fabs(off) > 0.12) at = is, since = now; else at += off * 0.08;
                    }
                }
            } else is_full = true;
        }
        if (is_full) signal.wait(is_open ? -1 : 0.1);
    }
}

extern "C" {
cm_player *cm_player_create(const char *name) { return new cm_player(name); }
void cm_player_destroy(cm_player *p) { delete p; }
int cm_player_fd(const cm_player *p) { return p->fd; }
void cm_player_seen(cm_player *p) { uint64_t n; (void)!read(p->fd, &n, sizeof n); }

void cm_player_load(cm_player *p, cm_source *s, double at, bool play) {
    Source fresh(s), old[3];
    {
        std::lock_guard l(p->m);
        old[0] = std::move(p->heard), old[1] = std::move(p->fed), old[2] = std::move(p->next);
        p->next = nullptr, p->switch_in = -1;
        p->heard = p->fed = fresh;
        p->begin(std::max(0., at));
        p->wants_to_play = play && s;
        if (fresh) fresh->start(at, &p->signal, p->fd);
        p->output.pause(!play);
    }
    p->signal.raise();
    p->news();
}
void cm_player_set_next(cm_player *p, cm_source *s) {
    Source fresh(s), old;
    { std::lock_guard l(p->m); old = std::move(p->next); p->next = fresh; }
    p->signal.raise();
}
void cm_player_seek(cm_player *p, double time) {
    {
        std::lock_guard l(p->m);
        if (!p->heard) return;
        const double length = p->heard->about.duration;
        if (length > 0) time = std::min(time, length);
        time = std::max(0., time);
        p->begin(time);
        p->heard->seek(time);
    }
    p->signal.raise();
    p->news();
}
void cm_player_play(cm_player *p, bool play) {
    double again = -1;
    {
        std::lock_guard l(p->m);
        if (!p->heard || play == p->wants_to_play) return;
        const double now = monotonic();
        p->wants_to_play = play;
        if (play) {
            if (p->has_ended) again = 0;
            else if (p->is_stepped) again = p->at;
            else if (p->switch_in >= 0) p->switch_in += now, p->go(now);
            else if (p->over_at >= 0) p->over_at += now, p->go(now);
            // Otherwise the first sound or picture starts the time, or what the speakers still have.
            else if (p->written > p->at) p->go(now);
            else if (p->is_sound_over) p->go(now);
        } else {
            if (p->switch_in >= 0) p->switch_in = std::max(0., p->switch_in - now);
            if (p->over_at >= 0) p->over_at = std::max(0., p->over_at - now);
            const double switching = p->switch_in, over = p->over_at;
            p->hold(now);
            p->switch_in = switching, p->over_at = over;
        }
        p->output.pause(!play);
    }
    if (again >= 0) cm_player_seek(p, again);
    p->signal.raise();
    p->news();
}
void cm_player_step(cm_player *p, bool forward) {
    double to = -1;
    {
        std::lock_guard l(p->m);
        if (!p->heard || !p->heard->video || p->wants_to_play) return;
        if (forward) p->is_first = p->is_stepped = true;
        else to = std::max(0., p->frame_time - 0.5 / std::max(1., p->heard->about.frame_rate));
    }
    if (to >= 0) cm_player_seek(p, to);
    p->news();
}
void cm_player_set_rate(cm_player *p, double rate) {
    rate = std::clamp(std::isfinite(rate) ? rate : 1, 0.25, 4.);
    double now;
    {
        std::lock_guard l(p->m);
        if (rate == p->rate) return;
        now = p->position(monotonic());
        p->hold(monotonic());
        p->rate = rate;
        if (p->has_ended) return;
    }
    cm_player_seek(p, now);
}
void cm_player_set_volume(cm_player *p, double volume) {
    { std::lock_guard l(p->m); p->volume = std::clamp(std::isfinite(volume) ? volume : 1, 0., 1.); }
    p->output.set_volume(volume);
}
void cm_player_set_equalizer(cm_player *p, bool on, double preamp, const double *bands) {
    Equalizer::Setting e{on, std::isfinite(preamp) ? preamp : 0, {}};
    for (int i = 0; i < Equalizer::kBands; i++) e.bands[size_t(i)] = std::isfinite(bands[i]) ? bands[i] : 0;
    { std::lock_guard l(p->m); if (e == p->equalizer) return; p->equalizer = e, p->equalizer_version++; }
    p->signal.raise();
}
void cm_equalize(bool on, double preamp, const double *bands, float *samples, size_t frames) {
    Equalizer::Setting e{on, preamp, {}};
    for (int i = 0; i < Equalizer::kBands; i++) e.bands[size_t(i)] = bands[i];
    Equalizer eq;
    eq.set(e);
    eq.apply(samples, frames);
}
void cm_player_choose(cm_player *p, char kind, int32_t index) {
    double now;
    Source s;
    {
        std::lock_guard l(p->m);
        if (!p->heard) return;
        s = p->heard, now = p->position(monotonic());
        p->begin(now);
        s->choose(kind, index, now);
    }
    p->signal.raise();
    p->news();
}
int32_t cm_player_chosen(cm_player *p, char kind) {
    std::lock_guard l(p->m);
    if (!p->heard) return -1;
    std::lock_guard k(p->heard->m);
    return kind == 'a' ? p->heard->audio_index : p->heard->text_index;
}
cm_state cm_player_state(cm_player *p) {
    std::lock_guard l(p->m);
    const double now = monotonic();
    return {p->heard.get(), p->heard ? p->position(now) : 0, p->heard ? p->heard->about.duration : 0, p->wants_to_play, p->has_ended,
            p->wants_to_play && !p->is_running && !p->has_ended, p->is_silent};
}
bool cm_player_take(cm_player *p, cm_frame *out, double *next) {
    *next = -1;
    bool has = false, has_ended = false;
    Source s;
    std::vector<void *> late;
    {
        std::lock_guard l(p->m);
        s = p->heard;
        if (!s || !s->video) return false;
        const double now = monotonic(), time = p->position(now);
        std::lock_guard k(s->m);
        if (p->is_first) {
            if (s->frames.empty()) return false;
            *out = s->frames.front(), s->frames.pop_front(), has = true, p->is_first = false;
            if (p->is_stepped) p->at = out->time;
        } else if (p->is_running || !p->is_stepped) {
            // Also right after a pause: what was due is shown, and a step goes on from there.
            while (!s->frames.empty() && s->frames.front().time <= time + 0.004) {
                if (has) late.push_back(out->owner);
                *out = s->frames.front(), s->frames.pop_front(), has = true;
            }
        }
        if (has) p->frame_time = out->time;
        if (p->is_running) {
            if (!s->frames.empty()) *next = std::max(0., (s->frames.front().time - time) / p->rate);
            else if (s->is_video_done) {
                // The last one is seen as long as any other, and the sound may be longer.
                const double end = std::max(p->frame_time + 1 / std::max(1., s->about.frame_rate), p->is_sound_over ? 0. : s->about.duration);
                *next = std::max(0., (end - time) / p->rate);
                if (!has && *next <= 0 && p->is_sound_over && (p->over_at < 0 || now >= p->over_at)) {
                    p->at = s->about.duration > 0 ? s->about.duration : time;
                    p->is_running = false, p->has_ended = has_ended = true, p->wants_to_play = false;
                }
            }
        }
    }
    for (void *o : late) cm_frame_release(o);
    if (has) s->video_signal.raise();
    if (has_ended) p->output.pause(true), p->news();
    return has;
}
size_t cm_player_text(cm_player *p, char *text, size_t size) {
    Source s;
    double now;
    { std::lock_guard l(p->m); s = p->heard, now = p->position(monotonic()); }
    double next;
    const std::string words = s ? s->text_at(now, &next) : "";
    if (size) { const size_t n = std::min(size - 1, words.size()); memcpy(text, words.data(), n); text[n] = 0; }
    return words.size();
}
}
