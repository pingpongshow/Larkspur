#include "source.h"

#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <cstring>

static bool is_text(const AVStream *s) {
    const AVCodecDescriptor *d = avcodec_descriptor_get(s->codecpar->codec_id);
    return s->codecpar->codec_type == AVMEDIA_TYPE_SUBTITLE && d && d->props & AV_CODEC_PROP_TEXT_SUB;
}
static void copy(char *to, size_t size, const char *from) { snprintf(to, size, "%s", from ? from : ""); }

cm_source::cm_source(Format f, bool is_remote) : file(std::move(f)), is_remote(is_remote) {
    AVFormatContext *c = file.get();
    // What lies before 0 only gets the decoder of the sound going, and is not for hearing.
    first = c->start_time == AV_NOPTS_VALUE ? 0 : std::max(0., double(c->start_time) / AV_TIME_BASE);
    about.duration = c->duration > 0 ? double(c->duration) / AV_TIME_BASE : 0;
    about.bit_rate = c->bit_rate;
    about.size = c->pb ? std::max<int64_t>(0, avio_size(c->pb)) : 0;
    copy(about.container, sizeof about.container, c->iformat->name);
    if (char *comma = strchr(about.container, ',')) *comma = 0;
    const int v = av_find_best_stream(c, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0), a = av_find_best_stream(c, AVMEDIA_TYPE_AUDIO, -1, v, nullptr, 0);
    if (v >= 0 && !(c->streams[v]->disposition & AV_DISPOSITION_ATTACHED_PIC) && avcodec_find_decoder(c->streams[v]->codecpar->codec_id)) {
        video = c->streams[v];
        AVCodecParameters *p = video->codecpar;
        AVRational shape = av_guess_sample_aspect_ratio(c, video, nullptr);
        double width = p->width;
        if (shape.num > 0 && shape.den > 0) width = width * shape.num / shape.den;
        const bool is_turned = quarter_turns(video) % 2;
        about.has_video = p->width > 0 && p->height > 0;
        about.width = is_turned ? p->height : int(std::lround(width)), about.height = is_turned ? int(std::lround(width)) : p->height;
        const AVRational rate = av_guess_frame_rate(c, video, nullptr);
        about.frame_rate = rate.num > 0 && rate.den > 0 ? av_q2d(rate) : 0;
        copy(about.video_codec, sizeof about.video_codec, avcodec_get_name(p->codec_id));
        video_queue.base = video->time_base;
        if (!about.has_video) video = nullptr;
    }
    if (a >= 0 && avcodec_find_decoder(c->streams[a]->codecpar->codec_id)) {
        AVCodecParameters *p = c->streams[a]->codecpar;
        about.has_audio = true, about.sample_rate = p->sample_rate, about.channels = p->ch_layout.nb_channels;
        copy(about.audio_codec, sizeof about.audio_codec, avcodec_get_name(p->codec_id));
        audio_index = a, audio_queue.base = c->streams[a]->time_base;
    }
    for (unsigned i = 0; i < c->nb_streams; i++) if (text_index < 0 && is_text(c->streams[i]) && c->streams[i]->disposition & AV_DISPOSITION_FORCED) text_index = int(i);
}
cm_source::~cm_source() {
    quit = true;
    read_signal.raise(), video_signal.raise();
    if (reader.joinable()) reader.join();
    if (drawer.joinable()) drawer.join();
    for (auto &f : frames) cm_frame_release(f.owner);
}
void cm_source::news() const { const uint64_t one = 1; if (fd >= 0) (void)!write(fd, &one, sizeof one); }

void cm_source::start(double at, Signal *audio, int news_fd) {
    audio_signal = audio, fd = news_fd;
    if (reader.joinable()) return seek(at);
    target = at, must_seek = at > 0;
    file->interrupt_callback = {[](void *p) { return int(static_cast<cm_source *>(p)->quit.load()); }, this};
    for (unsigned i = 0; i < file->nb_streams; i++) {
        AVStream *s = file->streams[i];
        const bool is_used = s == video || s->codecpar->codec_type == AVMEDIA_TYPE_AUDIO || is_text(s);
        s->discard = is_used ? AVDISCARD_DEFAULT : AVDISCARD_ALL;
    }
    reader = std::thread([this] { read(); });
    if (video) drawer = std::thread([this] { decode(); });
}
void cm_source::seek(double to) {
    {
        std::lock_guard l(m);
        serial++, target = std::max(0., to), must_seek = true, at_end = false, is_video_done = false;
        video_queue.clear(), audio_queue.clear(), texts.clear();
        for (auto &f : frames) cm_frame_release(f.owner);
        frames.clear();
    }
    read_signal.raise(), video_signal.raise();
    if (audio_signal) audio_signal->raise();
}
void cm_source::choose(char kind, int index, double at) {
    { std::lock_guard l(m); (kind == 'a' ? audio_index : text_index) = index; if (kind == 'a' && index >= 0) audio_queue.base = file->streams[index]->time_base; }
    seek(at);
}

double cm_source::Queue::seconds() const {
    const AVPacket *a = nullptr, *b = nullptr;
    for (auto i = entries.begin(); i != entries.end() && !a; ++i) if (i->packet && i->packet->dts != AV_NOPTS_VALUE) a = i->packet.get();
    for (auto i = entries.rbegin(); i != entries.rend() && !b; ++i) if (i->packet && i->packet->dts != AV_NOPTS_VALUE) b = i->packet.get();
    return a && b ? double(b->dts - a->dts) * av_q2d(base) : 0;
}
bool cm_source::is_full() const {
    if (video_queue.bytes + audio_queue.bytes > 96 << 20) return true;
    const double enough = is_remote ? 20 : 2;
    const auto has = [&](const Queue &q) { return q.seconds() > enough || (q.entries.size() > 4000); };
    return (!video || has(video_queue)) && (audio_index < 0 || has(audio_queue));
}

void cm_source::read() {
    Packet packet(av_packet_alloc());
    for (;;) {
        bool jump = false;
        double to = 0;
        uint64_t now;
        {
            std::unique_lock l(m);
            if (quit) return;
            now = serial;
            if (must_seek) jump = true, to = target, must_seek = false;
            else if (at_end || is_full()) { l.unlock(); read_signal.wait(); continue; }
        }
        if (jump) {
            const int64_t at = int64_t((to + first) * AV_TIME_BASE);
            if (av_seek_frame(file.get(), -1, at, AVSEEK_FLAG_BACKWARD) < 0) av_seek_frame(file.get(), -1, at, AVSEEK_FLAG_ANY);
            continue;
        }
        const int error = av_read_frame(file.get(), packet.get());
        bool was_read = false;
        {
            std::lock_guard l(m);
            if (now != serial) { if (error >= 0) av_packet_unref(packet.get()); continue; }
            if (error == AVERROR(EAGAIN)) continue;
            if (error < 0) {
                at_end = true;
                video_queue.entries.push_back({nullptr, serial, target});
                audio_queue.entries.push_back({nullptr, serial, target});
                was_read = true;
            } else {
                Queue *q = video && packet->stream_index == video->index ? &video_queue : packet->stream_index == audio_index ? &audio_queue : nullptr;
                if (q) {
                    q->bytes += size_t(packet->size) + sizeof(AVPacket);
                    q->entries.push_back({std::move(packet), serial, target});
                    packet.reset(av_packet_alloc());
                    was_read = true;
                } else if (packet->stream_index == text_index) add_text(packet.get(), now);
            }
        }
        if (!was_read) av_packet_unref(packet.get());
        video_signal.raise(), audio_signal->raise();
    }
}

/* ---- Texts ---- */

/* Without the marks for how it looks. */
static std::string plain(const char *ass) {
    const char *p = ass;
    for (int commas = 0; *p && commas < 8; p++) commas += *p == ',';
    std::string out;
    for (int depth = 0; *p; p++) {
        if (*p == '{') depth++;
        else if (*p == '}') depth = std::max(0, depth - 1);
        else if (depth) continue;
        else if (p[0] == '\\' && (p[1] == 'N' || p[1] == 'n')) out += '\n', p++;
        else if (p[0] == '\\' && p[1] == 'h') out += ' ', p++;
        else if (*p != '\r') out += *p;
    }
    while (!out.empty() && (out.back() == '\n' || out.back() == ' ')) out.pop_back();
    return out;
}
static void decode_text(AVCodecContext *decoder, const AVPacket *packet, AVRational base, double first, std::vector<Text> &into) {
    AVSubtitle subtitle{};
    int got = 0;
    if (avcodec_decode_subtitle2(decoder, &subtitle, &got, packet) < 0 || !got) return;
    const double at = packet->pts == AV_NOPTS_VALUE ? 0 : double(packet->pts) * av_q2d(base) - first;
    double end = at + double(packet->duration) * av_q2d(base);
    if (packet->duration <= 0) end = subtitle.end_display_time && subtitle.end_display_time != UINT32_MAX ? at + subtitle.end_display_time / 1000. : at + 4;
    std::string all;
    for (unsigned i = 0; i < subtitle.num_rects; i++) {
        const std::string one = subtitle.rects[i]->ass ? plain(subtitle.rects[i]->ass) : subtitle.rects[i]->text ? subtitle.rects[i]->text : "";
        if (!one.empty()) all += (all.empty() ? "" : "\n") + one;
    }
    avsubtitle_free(&subtitle);
    if (!all.empty()) into.push_back({at, end, all});
}
void cm_source::add_text(const AVPacket *packet, uint64_t) {
    if (text_opened != text_index) text_decoder = open_decoder(file->streams[text_index], false), text_opened = text_index;
    if (text_decoder) decode_text(text_decoder.get(), packet, file->streams[text_index]->time_base, first, texts);
    // A broadcast never ends.
    if (texts.size() > 2000) texts.erase(texts.begin(), texts.begin() + 1000);
}
std::string cm_source::text_at(double time, double *next) {
    std::lock_guard l(m);
    const std::vector<Text> *list = &texts;
    for (const Outside &o : outside) if (o.id == text_index) list = &o.list;
    std::string out;
    *next = -1;
    if (text_index < 0) return out;
    for (const Text &t : *list) {
        if (t.start <= time && time < t.end) out += (out.empty() ? "" : "\n") + t.text;
        for (double edge : {t.start, t.end}) if (edge > time && (*next < 0 || edge - time < *next)) *next = edge - time;
    }
    return out;
}
bool cm_source_add_texts(cm_source *s, const char *path, const char *language) {
    std::string problem;
    Format f = open_file(path, false, {nullptr, nullptr}, problem);
    if (!f) return false;
    const int index = av_find_best_stream(f.get(), AVMEDIA_TYPE_SUBTITLE, -1, -1, nullptr, 0);
    if (index < 0 || !is_text(f->streams[index])) return false;
    Codec decoder = open_decoder(f->streams[index], false);
    if (!decoder) return false;
    std::vector<Text> list;
    Packet packet(av_packet_alloc());
    while (list.size() < 50000 && av_read_frame(f.get(), packet.get()) >= 0) {
        if (packet->stream_index == index) decode_text(decoder.get(), packet.get(), f->streams[index]->time_base, 0, list);
        av_packet_unref(packet.get());
    }
    if (list.empty()) return false;
    std::lock_guard l(s->m);
    s->outside.push_back({1000 + int(s->outside.size()), std::move(list), language ? language : ""});
    return true;
}

/* ---- Pictures ---- */

void cm_source::decode() {
    Codec decoder = open_decoder(video, true);
    Converter converter;
    Frame frame(av_frame_alloc()), dropped;
    const double base = av_q2d(video->time_base), usual = about.frame_rate > 0 ? 1 / about.frame_rate : 0.04;
    const int turns = quarter_turns(video);
    uint64_t mine = 0;
    double until = 0, last = -1, dropped_at = 0;
    int broken = 0;
    const auto give = [&](Frame f, double time) {
        cm_frame out;
        if (!describe_shared(f, turns, time, &out)) {
            if (!converter.convert(f)) return;
            out = describe(std::move(f), turns, time);
        }
        for (;;) {
            {
                std::lock_guard l(m);
                if (quit || mine != serial) return cm_frame_release(out.owner);
                if (frames.size() < 4) {
                    frames.push_back(out);
                    break;
                }
            }
            video_signal.wait();
        }
        news();
        audio_signal->raise();
    };
    for (;;) {
        Entry entry;
        {
            std::unique_lock l(m);
            if (quit) return;
            if (video_queue.entries.empty()) { l.unlock(); video_signal.wait(); continue; }
            entry = std::move(video_queue.entries.front());
            video_queue.entries.pop_front();
            if (entry.packet) video_queue.bytes -= size_t(entry.packet->size) + sizeof(AVPacket);
        }
        read_signal.raise();
        if (entry.serial != mine) {
            if (decoder) avcodec_flush_buffers(decoder.get());
            mine = entry.serial, until = entry.target, last = -1, broken = 0;
            dropped.reset();
        }
        if (decoder) {
            // Far from the wanted one, those that no other needs are left out.
            const bool is_far = entry.packet && entry.packet->pts != AV_NOPTS_VALUE && double(entry.packet->pts) * base - first < until - 0.3;
            decoder->skip_frame = is_far ? AVDISCARD_NONREF : AVDISCARD_DEFAULT;
            int error = avcodec_send_packet(decoder.get(), entry.packet.get());
            if (error < 0 && error != AVERROR_EOF && decoder->hw_device_ctx && ++broken > 2) {
                // The graphics chip cannot do it after all.
                decoder = open_decoder(video, false);
                { std::lock_guard l(m); if (mine != serial) continue; until = last > 0 ? last : until; }
                seek(until);
                continue;
            }
            while ((error = avcodec_receive_frame(decoder.get(), frame.get())) == 0) {
                double time = frame->best_effort_timestamp == AV_NOPTS_VALUE ? (last < 0 ? until : last + usual) : double(frame->best_effort_timestamp) * base - first;
                const double length = frame->duration > 0 ? double(frame->duration) * base : usual;
                last = time;
                Frame one = std::move(frame);
                frame.reset(av_frame_alloc());
                if (time + length <= until + 0.0005) { dropped = std::move(one), dropped_at = time; continue; }
                dropped.reset();
                give(std::move(one), time);
                { std::lock_guard l(m); if (quit || mine != serial) break; }
            }
        }
        if (!entry.packet) {
            // Behind the last one that is the last one.
            if (dropped) give(std::move(dropped), dropped_at);
            { std::lock_guard l(m); if (mine == serial) is_video_done = true; }
            news();
            audio_signal->raise();
        }
    }
}
bool cm_source::can_begin() { std::lock_guard l(m); return !video || !frames.empty() || is_video_done; }

/* ---- Sound ---- */

bool cm_source::build(const AVFrame *f, double rate) {
    sound.graph.reset(avfilter_graph_alloc());
    AVFilterGraph *g = sound.graph.get();
    g->nb_threads = 1;
    char layout[128], in[256];
    AVChannelLayout from{};
    if (f->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC) av_channel_layout_default(&from, f->ch_layout.nb_channels); else av_channel_layout_copy(&from, &f->ch_layout);
    av_channel_layout_describe(&from, layout, sizeof layout);
    av_channel_layout_uninit(&from);
    snprintf(in, sizeof in, "time_base=1/%d:sample_rate=%d:sample_fmt=%s:channel_layout=%s", f->sample_rate, f->sample_rate, av_get_sample_fmt_name(AVSampleFormat(f->format)), layout);
    std::string chain = "aresample=48000,aformat=sample_fmts=flt:channel_layouts=stereo";
    if (std::fabs(gain) > 0.01) chain += ",volume=" + std::to_string(std::clamp(gain, -24., 24.)) + "dB,alimiter=limit=0.98:level=disabled";
    // One of them can only do so much.
    for (double left = rate; std::fabs(left - 1) > 0.001;) {
        const double part = std::clamp(left, 0.5, 2.);
        chain += ",atempo=" + std::to_string(part);
        left /= part;
    }
    AVFilterInOut *inputs = nullptr, *outputs = nullptr;
    bool good = avfilter_graph_create_filter(&sound.in, avfilter_get_by_name("abuffer"), "in", in, nullptr, g) >= 0 &&
                avfilter_graph_create_filter(&sound.out, avfilter_get_by_name("abuffersink"), "out", nullptr, nullptr, g) >= 0;
    if (good) {
        outputs = avfilter_inout_alloc(), inputs = avfilter_inout_alloc();
        outputs->name = av_strdup("in"), outputs->filter_ctx = sound.in, inputs->name = av_strdup("out"), inputs->filter_ctx = sound.out;
        good = avfilter_graph_parse_ptr(g, chain.c_str(), &inputs, &outputs, nullptr) >= 0 && avfilter_graph_config(g, nullptr) >= 0;
        avfilter_inout_free(&inputs), avfilter_inout_free(&outputs);
    }
    if (!good) sound.graph.reset();
    sound.format = f->format, sound.rate = f->sample_rate, sound.channels = f->ch_layout.nb_channels, sound.speed = rate;
    return good;
}

Pull cm_source::pull(std::vector<float> &out, double &time, double rate) {
    Frame frame(av_frame_alloc());
    auto &s = sound;
    const auto result = [&](int count, const float *from) {
        long begin = std::min<long>(s.skip, count);
        s.skip -= begin;
        out.assign(from + begin * 2, from + count * 2);
        time = s.time + double(begin) / kRate * s.speed;
        s.time += double(count) / kRate * s.speed;
        return !out.empty();
    };
    for (;;) {
        bool is_old;
        { std::lock_guard l(m); is_old = s.serial != serial; }
        if (!is_old && s.graph && av_buffersink_get_frame(s.out, frame.get()) >= 0) {
            const bool has = result(frame->nb_samples, reinterpret_cast<const float *>(frame->data[0]));
            av_frame_unref(frame.get());
            if (has) return Pull::data;
            continue;
        }
        if (!is_old && s.is_drained) return Pull::end;
        if (!is_old && s.decoder) {
            const int error = avcodec_receive_frame(s.decoder.get(), frame.get());
            if (error == 0) {
                const double length = double(frame->nb_samples) / frame->sample_rate;
                double at = frame->best_effort_timestamp == AV_NOPTS_VALUE ? (s.expected < 0 ? s.target : s.expected) : double(frame->best_effort_timestamp) * av_q2d(s.decoder->pkt_timebase) - first;
                if (at + length <= s.target) { s.expected = at + length; s.time = -1; av_frame_unref(frame.get()); continue; }
                const bool is_other = !s.graph || s.format != frame->format || s.rate != frame->sample_rate || s.channels != frame->ch_layout.nb_channels || s.speed != rate;
                if (is_other && !build(frame.get(), rate)) { s.has_failed = s.is_drained = true; return Pull::end; }
                if (s.time < 0) {
                    s.time = at;
                    s.skip = at < s.target ? std::lround((s.target - at) / rate * kRate) : 0;
                } else if (std::fabs(at - s.expected) > 0.1) {
                    const double gap = at - s.expected;
                    // Silence for what is missing.
                    if (gap > 0 && gap < 30) {
                        out.assign(size_t(gap / rate * kRate) * 2, 0.f);
                        time = s.time, s.time = at, s.expected = at + length;
                        frame->pts = AV_NOPTS_VALUE;
                        av_buffersrc_add_frame(s.in, frame.get());
                        return Pull::data;
                    }
                    s.time += gap;
                }
                s.expected = at + length;
                frame->pts = AV_NOPTS_VALUE;
                if (av_buffersrc_add_frame(s.in, frame.get()) < 0) av_frame_unref(frame.get());
                continue;
            }
            if (error == AVERROR_EOF) {
                if (s.graph) (void)!av_buffersrc_add_frame(s.in, nullptr);
                // What the filters still have comes first.
                if (s.graph && av_buffersink_get_frame(s.out, frame.get()) >= 0) {
                    const bool has = result(frame->nb_samples, reinterpret_cast<const float *>(frame->data[0]));
                    if (has) return Pull::data;
                    continue;
                }
                s.is_drained = true;
                return Pull::end;
            }
        }
        Entry entry;
        int index;
        {
            std::lock_guard l(m);
            index = audio_index;
            if (index < 0) return Pull::end;
            if (audio_queue.entries.empty()) return Pull::need;
            entry = std::move(audio_queue.entries.front());
            audio_queue.entries.pop_front();
            if (entry.packet) audio_queue.bytes -= size_t(entry.packet->size) + sizeof(AVPacket);
        }
        read_signal.raise();
        if (entry.serial != s.serial) {
            if (index != s.index) s.decoder = open_decoder(file->streams[index], false), s.index = index;
            else if (s.decoder) avcodec_flush_buffers(s.decoder.get());
            s.graph.reset();
            s.serial = entry.serial, s.target = entry.target, s.expected = -1, s.time = -1, s.skip = 0, s.is_drained = false;
        }
        if (!s.decoder) { s.is_drained = true; return Pull::end; }
        avcodec_send_packet(s.decoder.get(), entry.packet.get());
    }
}

/* ---- For others ---- */

extern "C" {
cm_source *cm_source_open(const char *path, bool remote, char *problem, size_t size) {
    std::string words;
    Format file = open_file(path, remote, {nullptr, nullptr}, words);
    if (file) {
        auto *s = new cm_source(std::move(file), remote);
        if (s->about.has_video || s->about.has_audio) return s;
        delete s;
        words = "There is no film and no sound in this file that can be played.";
    }
    copy(problem, size, words.c_str());
    return nullptr;
}
void cm_source_close(cm_source *s) { delete s; }
cm_about cm_source_about(const cm_source *s) { return s->about; }
void cm_source_set_gain(cm_source *s, double decibels) { s->gain = std::isfinite(decibels) ? decibels : 0; }

const char *cm_source_tag(const cm_source *s, const char *key) {
    const AVDictionaryEntry *e = av_dict_get(s->file->metadata, key, nullptr, 0);
    // Ogg keeps them with the sound.
    for (unsigned i = 0; !e && i < s->file->nb_streams; i++) if (s->file->streams[i]->codecpar->codec_type == AVMEDIA_TYPE_AUDIO) e = av_dict_get(s->file->streams[i]->metadata, key, nullptr, 0);
    return e ? e->value : nullptr;
}
void cm_source_tags(const cm_source *s, void *with, void (*each)(void *, const char *, const char *)) {
    const AVDictionaryEntry *e = nullptr;
    while ((e = av_dict_iterate(s->file->metadata, e))) each(with, e->key, e->value);
    for (unsigned i = 0; i < s->file->nb_streams; i++) {
        if (s->file->streams[i]->codecpar->codec_type != AVMEDIA_TYPE_AUDIO) continue;
        for (e = nullptr; (e = av_dict_iterate(s->file->streams[i]->metadata, e));) if (!av_dict_get(s->file->metadata, e->key, nullptr, 0)) each(with, e->key, e->value);
        break;
    }
}
const uint8_t *cm_source_cover(const cm_source *s, size_t *size) {
    const AVStream *best = nullptr;
    for (unsigned i = 0; i < s->file->nb_streams; i++) {
        const AVStream *one = s->file->streams[i];
        if (!(one->disposition & AV_DISPOSITION_ATTACHED_PIC) || one->attached_pic.size <= 0) continue;
        const AVDictionaryEntry *kind = av_dict_get(one->metadata, "comment", nullptr, 0);
        if (!best || (kind && !strcmp(kind->value, "Cover (front)"))) best = one;
    }
    *size = best ? size_t(best->attached_pic.size) : 0;
    return best ? best->attached_pic.data : nullptr;
}
int32_t cm_source_tracks(const cm_source *s, cm_track *out, int32_t most) {
    int32_t count = 0;
    for (unsigned i = 0; i < s->file->nb_streams && count < most; i++) {
        const AVStream *one = s->file->streams[i];
        const bool is_sound = one->codecpar->codec_type == AVMEDIA_TYPE_AUDIO && avcodec_find_decoder(one->codecpar->codec_id);
        if (!is_sound && !is_text(one)) continue;
        cm_track &t = out[count++];
        t = {is_sound ? 'a' : 's', int32_t(i), {}, {}, bool(one->disposition & AV_DISPOSITION_DEFAULT), bool(one->disposition & AV_DISPOSITION_FORCED)};
        const AVDictionaryEntry *language = av_dict_get(one->metadata, "language", nullptr, 0), *title = av_dict_get(one->metadata, "title", nullptr, 0);
        copy(t.language, sizeof t.language, language && strcmp(language->value, "und") ? language->value : "");
        copy(t.title, sizeof t.title, title ? title->value : "");
    }
    for (size_t i = 0; i < s->outside.size() && count < most; i++) {
        out[count] = {'s', s->outside[i].id, {}, {}, false, false};
        copy(out[count].language, sizeof out[count].language, s->outside[i].language.c_str());
        count++;
    }
    return count;
}
int32_t cm_source_chapters(const cm_source *s, cm_chapter *out, int32_t most) {
    const int32_t count = std::min(most, int32_t(s->file->nb_chapters));
    for (int32_t i = 0; i < count; i++) {
        const AVChapter *c = s->file->chapters[i];
        out[i].start = double(c->start) * av_q2d(c->time_base) - s->first, out[i].end = double(c->end) * av_q2d(c->time_base) - s->first;
        const AVDictionaryEntry *title = av_dict_get(c->metadata, "title", nullptr, 0);
        copy(out[i].title, sizeof out[i].title, title ? title->value : "");
    }
    return count;
}
}
