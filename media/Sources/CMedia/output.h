#pragma once
#include <pulse/pulseaudio.h>

#include "common.h"

/* A stream to the speakers: both channels as floats, 48000 times a second. */
class Output {
    struct Parts { pa_threaded_mainloop *loop = nullptr; pa_context *context = nullptr; pa_stream *stream = nullptr; };
    Parts parts;
    std::mutex gate; // For `parts`, and what the next ones begin with. Never held while somebody waits.
    Signal &signal;
    std::string name;
    double volume = 1;
    bool is_quick = true, is_paused = false;
    static pa_buffer_attr attributes(bool is_quick);
    static void free(Parts &);
    /* Runs it with the stream, if there is one that works. */
    template <class F> bool with(F f);

public:
    Output(std::string name, Signal &signal) : signal(signal), name(std::move(name)) {}
    ~Output() { free(parts); }
    /* Waits for the sound service. Only the thread for sound may call this. */
    bool open(bool is_film);
    /* Returns how many samples it took, or -1 if there is no service any more. */
    long write(const float *samples, size_t count);
    /* In seconds, until what is written next is heard. */
    double latency();
    void pause(bool);
    void flush();
    /* Plays what there is, though it is little. */
    void finish();
    void set_volume(double);
};
