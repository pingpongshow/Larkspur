#pragma once
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavfilter/avfilter.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libavutil/display.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_drm.h>
#include <libavutil/mastering_display_metadata.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>
}
#include "include/cmedia.h"

template <auto F> struct Free { template <class T> void operator()(T *p) const { F(&p); } };
using Packet = std::unique_ptr<AVPacket, Free<av_packet_free>>;
using Frame = std::unique_ptr<AVFrame, Free<av_frame_free>>;
using Codec = std::unique_ptr<AVCodecContext, Free<avcodec_free_context>>;
using Graph = std::unique_ptr<AVFilterGraph, Free<avfilter_graph_free>>;
using Format = std::unique_ptr<AVFormatContext, Free<avformat_close_input>>;

/* Wakes one thread. It may be raised before anybody waits, and nothing else is
 * ever locked while it is, so it can be raised from everywhere. */
class Signal {
    std::mutex m;
    std::condition_variable c;
    bool is_set = false;

public:
    void raise() {
        { std::lock_guard l(m); is_set = true; }
        c.notify_one();
    }
    /* With `seconds` it goes on after that at the latest. */
    void wait(double seconds = -1) {
        std::unique_lock l(m);
        if (seconds < 0) c.wait(l, [&] { return is_set; });
        else c.wait_for(l, std::chrono::duration<double>(seconds), [&] { return is_set; });
        is_set = false;
    }
};

/* Opens a file without letting it lead anywhere else. */
Format open_file(const char *path, bool remote, AVIOInterruptCB stop, std::string &problem);
Codec open_decoder(const AVStream *, bool hardware);
/* Turns what decoders give into what can be drawn. */
class Converter {
    SwsContext *sws = nullptr;

public:
    ~Converter() { sws_freeContext(sws); }
    /* With `most` above 0 it gets smaller, to fit. */
    bool convert(Frame &, int most = 0);
};
int quarter_turns(const AVStream *);
/* The frame goes into it. */
cm_frame describe(Frame, int turns, double time);
/* The same for one that stays on the graphics chip, if it can. Else the frame is as before. */
bool describe_shared(Frame &, int turns, double time, cm_frame *);
