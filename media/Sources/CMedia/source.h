#pragma once
#include <atomic>
#include <deque>
#include <thread>

#include "common.h"

enum class Pull { data, need, end };
constexpr int kRate = 48000;

struct Text { double start, end; std::string text; };

/* One file. A thread reads it, another one decodes its pictures, and the player's
 * thread for sound decodes that. A jump gets a new `serial`; what is from an
 * older one is thrown away wherever it is met. */
struct cm_source {
    cm_source(Format, bool is_remote);
    ~cm_source();

    void start(double at, Signal *audio, int fd);
    void seek(double to);
    void choose(char kind, int index, double at);
    /* For the thread for sound: both channels in turn. */
    Pull pull(std::vector<float> &out, double &time, double rate);
    /* Nothing to see is missing that should be there at first. */
    bool can_begin();
    std::string text_at(double time, double *next);

    Format file;
    cm_about about{};
    AVStream *video = nullptr;
    double first = 0; // When it begins, in its own time.
    struct Outside { int id; std::vector<Text> list; std::string language; };
    std::vector<Outside> outside; // Texts from files of their own.
    double gain = 0;

    // All of this belongs to the lock.
    std::mutex m;
    uint64_t serial = 1;
    int audio_index = -1, text_index = -1;
    bool at_end = false, is_video_done = false;
    std::deque<cm_frame> frames;
    double target = 0;

    Signal read_signal, video_signal;

private:
    struct Entry { Packet packet; uint64_t serial; double target; };
    struct Queue {
        std::deque<Entry> entries;
        size_t bytes = 0;
        double seconds() const;
        AVRational base{1, 1};
        void clear() { entries.clear(), bytes = 0; }
    };
    void read();
    void decode();
    void add_text(const AVPacket *, uint64_t);
    bool is_full() const;
    void news() const;

    Queue video_queue, audio_queue;
    std::vector<Text> texts;
    Codec text_decoder;
    int text_opened = -1;
    bool must_seek = false;
    std::atomic<bool> quit = false;
    std::thread reader, drawer;
    Signal *audio_signal = nullptr;
    int fd = -1;
    bool is_remote;

    // Only for the thread for sound.
    struct {
        Codec decoder;
        Graph graph;
        AVFilterContext *in = nullptr, *out = nullptr;
        uint64_t serial = 0;
        int index = -1, format = -1, rate = 0, channels = 0;
        double speed = 1, target = 0, expected = -1, time = -1;
        long skip = 0;
        bool is_drained = false, has_failed = false;
    } sound;
    bool build(const AVFrame *, double rate);
};
