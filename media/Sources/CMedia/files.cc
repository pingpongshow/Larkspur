#include <algorithm>
#include <cmath>
#include <cstring>

#include "common.h"

static std::string words(int error) {
    switch (error) {
        case AVERROR(ENOENT): return "The file is no longer there.";
        case AVERROR(EACCES): return "You are not allowed to open this file.";
        case AVERROR_INVALIDDATA: return "This file is damaged, or no film and no sound.";
        case AVERROR_PROTOCOL_NOT_FOUND: case AVERROR_DEMUXER_NOT_FOUND: case AVERROR_DECODER_NOT_FOUND: return "This kind of file can’t be played.";
        case AVERROR_HTTP_NOT_FOUND: return "There is nothing at this address.";
        case AVERROR_HTTP_FORBIDDEN: case AVERROR_HTTP_UNAUTHORIZED: return "The server does not let you have this.";
        case AVERROR(ETIMEDOUT): case AVERROR(EHOSTUNREACH): case AVERROR(ENETUNREACH): case AVERROR(ECONNREFUSED): return "The server does not answer.";
        default: return "The file can’t be played.";
    }
}

Format open_file(const char *path, bool remote, AVIOInterruptCB stop, std::string &problem) {
    av_log_set_level(AV_LOG_QUIET);
    AVFormatContext *f = avformat_alloc_context();
    if (!f) return nullptr;
    f->interrupt_callback = stop;
    // A playlist could otherwise name any file or address there is.
    AVDictionary *options = nullptr;
    av_dict_set(&options, "protocol_whitelist", remote ? "http,https,tls,tcp,crypto,hls" : "file", 0);
    if (remote) av_dict_set(&options, "timeout", "15000000", 0);
    // A name with a colon would be taken for an address.
    const std::string name = remote ? path : std::string("file:") + path;
    int error = avformat_open_input(&f, name.c_str(), nullptr, &options);
    av_dict_free(&options);
    if (error < 0) { problem = words(error); return nullptr; }
    Format file(f);
    error = avformat_find_stream_info(f, nullptr);
    if (error < 0) { problem = words(error); return nullptr; }
    return file;
}

static AVPixelFormat choose(AVCodecContext *c, const AVPixelFormat *formats) {
    for (const AVPixelFormat *p = formats; *p != AV_PIX_FMT_NONE; p++) if (*p == AV_PIX_FMT_VAAPI) return *p;
    c->opaque = nullptr; // No longer on the graphics chip.
    for (const AVPixelFormat *p = formats; *p != AV_PIX_FMT_NONE; p++) if (!(av_pix_fmt_desc_get(*p)->flags & AV_PIX_FMT_FLAG_HWACCEL)) return *p;
    return formats[0];
}

Codec open_decoder(const AVStream *stream, bool hardware) {
    const AVCodec *codec = avcodec_find_decoder(stream->codecpar->codec_id);
    if (!codec) return nullptr;
    Codec c(avcodec_alloc_context3(codec));
    if (!c || avcodec_parameters_to_context(c.get(), stream->codecpar) < 0) return nullptr;
    c->pkt_timebase = stream->time_base;
    if (codec->type == AVMEDIA_TYPE_VIDEO) {
        c->thread_count = 0;
        c->thread_type = FF_THREAD_FRAME | FF_THREAD_SLICE;
        // Small films are cheap without it, and every driver has its own faults.
        if (hardware && int64_t(c->width) * c->height > 1280 * 720 && avcodec_get_hw_config(codec, 0)) {
            for (int i = 0; const AVCodecHWConfig *config = avcodec_get_hw_config(codec, i); i++) {
                if (config->device_type != AV_HWDEVICE_TYPE_VAAPI || !(config->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX)) continue;
                if (av_hwdevice_ctx_create(&c->hw_device_ctx, AV_HWDEVICE_TYPE_VAAPI, nullptr, nullptr, 0) >= 0) {
                    c->get_format = choose;
                    // Those that wait for their moment, the one that is seen, and those still being drawn.
                    c->extra_hw_frames = 10;
                }
                break;
            }
        }
    }
    return avcodec_open2(c.get(), codec, nullptr) < 0 ? nullptr : std::move(c);
}

bool Converter::convert(Frame &frame, int most) {
    if (frame->hw_frames_ctx) {
        Frame here(av_frame_alloc());
        if (av_hwframe_transfer_data(here.get(), frame.get(), 0) < 0) return false;
        av_frame_copy_props(here.get(), frame.get());
        frame = std::move(here);
    }
    int width = frame->width, height = frame->height;
    if (width <= 0 || height <= 0) return false;
    if (most > 0 && std::max(width, height) > most) {
        const double f = double(most) / std::max(width, height);
        width = std::max(2, int(std::lround(width * f / 2)) * 2), height = std::max(2, int(std::lround(height * f / 2)) * 2);
    }
    const auto format = AVPixelFormat(frame->format);
    // Films in HDR keep all their steps of light, which they spread far wider. In 8 bits it would show bands.
    const bool deep = frame->color_trc == AVCOL_TRC_SMPTE2084 || frame->color_trc == AVCOL_TRC_ARIB_STD_B67;
    const AVPixelFormat target = deep ? AV_PIX_FMT_YUV420P16 : AV_PIX_FMT_YUV420P;
    const bool fits = deep ? format == AV_PIX_FMT_YUV420P16 : format == AV_PIX_FMT_YUV420P || format == AV_PIX_FMT_YUVJ420P || format == AV_PIX_FMT_NV12 || format == AV_PIX_FMT_YUV422P ||
                      format == AV_PIX_FMT_YUVJ422P || format == AV_PIX_FMT_YUV444P || format == AV_PIX_FMT_YUVJ444P;
    if (format == AV_PIX_FMT_YUVJ420P || format == AV_PIX_FMT_YUVJ422P || format == AV_PIX_FMT_YUVJ444P) frame->color_range = AVCOL_RANGE_JPEG;
    // Some write from the bottom up.
    const bool is_upright = frame->linesize[0] > 0;
    if (fits && is_upright && width == frame->width && height == frame->height) return true;

    Frame out(av_frame_alloc());
    out->format = target, out->width = width, out->height = height;
    if (av_frame_get_buffer(out.get(), 0) < 0) return false;
    av_frame_copy_props(out.get(), frame.get());
    out->crop_left = out->crop_right = out->crop_top = out->crop_bottom = 0;
    const AVPixFmtDescriptor *about = av_pix_fmt_desc_get(format);
    if (!about) return false;
    const bool is_rgb = about->flags & AV_PIX_FMT_FLAG_RGB;
    sws = sws_getCachedContext(sws, frame->width, frame->height, format, width, height, target, most > 0 ? SWS_AREA : SWS_BILINEAR, nullptr, nullptr, nullptr);
    if (!sws) return false;
    if (is_rgb) {
        const int *matrix = sws_getCoefficients(SWS_CS_ITU709);
        sws_setColorspaceDetails(sws, matrix, 1, matrix, 0, 0, 1 << 16, 1 << 16);
        out->colorspace = AVCOL_SPC_BT709, out->color_range = AVCOL_RANGE_MPEG;
    } else {
        const int full = frame->color_range == AVCOL_RANGE_JPEG;
        const int *matrix = sws_getCoefficients(SWS_CS_DEFAULT); // The same on both sides changes nothing.
        sws_setColorspaceDetails(sws, matrix, full, matrix, full, 0, 1 << 16, 1 << 16);
    }
    if (sws_scale(sws, frame->data, frame->linesize, 0, frame->height, out->data, out->linesize) <= 0) return false;
    frame = std::move(out);
    return true;
}

int quarter_turns(const AVStream *stream) {
    const AVPacketSideData *side = av_packet_side_data_get(stream->codecpar->coded_side_data, stream->codecpar->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX);
    if (!side || side->size < 9 * 4) return 0;
    const double angle = -av_display_rotation_get(reinterpret_cast<const int32_t *>(side->data));
    return std::isfinite(angle) ? ((int(std::lround(angle / 90)) % 4) + 4) % 4 : 0;
}

/* What a picture that is handed out needs to live. */
struct Held {
    Frame frame;
    Frame on_chip;
};
static std::atomic<bool> shares = false;
void cm_share_frames(bool may) { shares = may; }

static cm_frame describe_as(const AVFrame *f, AVPixelFormat format, int turns, double time) {
    const AVPixFmtDescriptor *about = av_pix_fmt_desc_get(format);
    const int matrix = f->colorspace == AVCOL_SPC_BT2020_NCL || f->colorspace == AVCOL_SPC_BT2020_CL ? 2020 : f->colorspace == AVCOL_SPC_BT709 ? 709 :
                       f->colorspace == AVCOL_SPC_UNSPECIFIED && f->height > 576 ? 709 : 601;
    cm_frame out{};
    out.width = f->width, out.height = f->height, out.down_x = 1 << about->log2_chroma_w, out.down_y = 1 << about->log2_chroma_h;
    out.matrix = matrix, out.is_full_range = f->color_range == AVCOL_RANGE_JPEG, out.turns = turns, out.time = time;
    out.transfer = f->color_trc == AVCOL_TRC_SMPTE2084 ? 1 : f->color_trc == AVCOL_TRC_ARIB_STD_B67 ? 2 : 0;
    out.is_deep = format == AV_PIX_FMT_YUV420P16;
    // The brightest that is in it, else the brightest of the screen it was made on.
    if (const AVFrameSideData *side = av_frame_get_side_data(f, AV_FRAME_DATA_CONTENT_LIGHT_LEVEL))
        out.peak = float(reinterpret_cast<const AVContentLightMetadata *>(side->data)->MaxCLL);
    if (const AVFrameSideData *side = av_frame_get_side_data(f, AV_FRAME_DATA_MASTERING_DISPLAY_METADATA); side && out.peak <= 0) {
        const auto *screen = reinterpret_cast<const AVMasteringDisplayMetadata *>(side->data);
        if (screen->has_luminance) out.peak = float(av_q2d(screen->max_luminance));
    }
    return out;
}
static void set_planes(const AVFrame *f, cm_frame &out) {
    for (int i = 0; i < 3; i++) out.planes[i] = f->data[i], out.strides[i] = f->data[i] ? size_t(f->linesize[i]) : 0;
}

cm_frame describe(Frame frame, int turns, double time) {
    cm_frame out = describe_as(frame.get(), AVPixelFormat(frame->format), turns, time);
    set_planes(frame.get(), out);
    out.owner = new Held{std::move(frame), nullptr};
    return out;
}

bool describe_shared(Frame &frame, int turns, double time, cm_frame *out) {
    if (!shares || !frame->hw_frames_ctx || frame->format != AV_PIX_FMT_VAAPI) return false;
    const AVPixelFormat format = reinterpret_cast<const AVHWFramesContext *>(frame->hw_frames_ctx->data)->sw_format;
    if (format != AV_PIX_FMT_NV12 && format != AV_PIX_FMT_P010) return false;
    Frame map(av_frame_alloc());
    map->format = AV_PIX_FMT_DRM_PRIME;
    // This also waits until it is decoded.
    if (av_hwframe_map(map.get(), frame.get(), AV_HWFRAME_MAP_READ) < 0) return false;
    const auto *all = reinterpret_cast<const AVDRMFrameDescriptor *>(map->data[0]);
    if (all->nb_layers != 2) return false;
    *out = describe_as(frame.get(), format, turns, time);
    for (int i = 0; i < 2; i++) {
        const AVDRMLayerDescriptor &layer = all->layers[i];
        // More than one is a compressed picture with its notes, which not every chip reads again.
        if (layer.nb_planes != 1) return false;
        const AVDRMPlaneDescriptor &plane = layer.planes[0];
        out->shared[i] = {all->objects[plane.object_index].fd, layer.format, uint32_t(plane.offset), uint32_t(plane.pitch), all->objects[plane.object_index].format_modifier};
    }
    out->is_shared = true;
    out->owner = new Held{std::move(map), std::move(frame)};
    return true;
}

bool cm_frame_load(void *owner, cm_frame *out) {
    auto *held = static_cast<Held *>(owner);
    if (!held->on_chip) return false;
    Frame here(av_frame_clone(held->on_chip.get()));
    Converter converter;
    if (!here || !converter.convert(here)) return false;
    const int turns = out->turns;
    const double time = out->time;
    *out = describe_as(here.get(), AVPixelFormat(here->format), turns, time);
    set_planes(here.get(), *out);
    out->owner = owner;
    held->frame = std::move(here);
    return true;
}
void cm_frame_release(void *owner) { delete static_cast<Held *>(owner); }

/* ---- Single pictures ---- */

struct cm_stills {
    Format file;
    Codec decoder;
    Converter converter;
    AVStream *stream;
    double start;
};
cm_stills *cm_stills_open(const char *path) {
    std::string problem;
    Format file = open_file(path, false, {nullptr, nullptr}, problem);
    if (!file) return nullptr;
    const int index = av_find_best_stream(file.get(), AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    if (index < 0 || file->streams[index]->disposition & AV_DISPOSITION_ATTACHED_PIC) return nullptr;
    Codec decoder = open_decoder(file->streams[index], false);
    if (!decoder) return nullptr;
    for (unsigned i = 0; i < file->nb_streams; i++) if (int(i) != index) file->streams[i]->discard = AVDISCARD_ALL;
    AVStream *stream = file->streams[index];
    const double start = file->start_time == AV_NOPTS_VALUE ? 0 : double(file->start_time) / AV_TIME_BASE;
    return new cm_stills{std::move(file), std::move(decoder), {}, stream, start};
}
bool cm_stills_take(cm_stills *s, double time, bool exact, int32_t most, cm_frame *out) {
    const double base = av_q2d(s->stream->time_base);
    const int64_t at = int64_t((time + s->start) * AV_TIME_BASE);
    if (av_seek_frame(s->file.get(), -1, at, AVSEEK_FLAG_BACKWARD) < 0 && time > 0) av_seek_frame(s->file.get(), -1, at, 0);
    avcodec_flush_buffers(s->decoder.get());
    Packet packet(av_packet_alloc());
    Frame frame(av_frame_alloc()), last;
    double when = 0;
    // Never read forever in a file that has no pictures left.
    for (int tries = 0; tries < 3000;) {
        const int error = avcodec_receive_frame(s->decoder.get(), frame.get());
        if (error == 0) {
            when = frame->best_effort_timestamp == AV_NOPTS_VALUE ? time : double(frame->best_effort_timestamp) * base - s->start;
            const double length = frame->duration > 0 ? double(frame->duration) * base : 0.001;
            last = std::move(frame);
            frame.reset(av_frame_alloc());
            if (!exact || when + length > time) break;
            continue;
        }
        if (error != AVERROR(EAGAIN)) break;
        tries++;
        const int read = av_read_frame(s->file.get(), packet.get());
        if (read < 0) { if (avcodec_send_packet(s->decoder.get(), nullptr) < 0) break; continue; }
        if (packet->stream_index == s->stream->index) avcodec_send_packet(s->decoder.get(), packet.get());
        av_packet_unref(packet.get());
    }
    if (!last || !s->converter.convert(last, most)) return false;
    *out = describe(std::move(last), quarter_turns(s->stream), when);
    return true;
}
void cm_stills_close(cm_stills *s) { delete s; }

bool cm_loudness(const char *path, float *parts, int32_t count, const volatile bool *stop) {
    std::string problem;
    Format file = open_file(path, false, {nullptr, nullptr}, problem);
    if (!file || count <= 0 || file->duration <= 0) return false;
    const int index = av_find_best_stream(file.get(), AVMEDIA_TYPE_AUDIO, -1, -1, nullptr, 0);
    if (index < 0) return false;
    Codec decoder = open_decoder(file->streams[index], false);
    if (!decoder) return false;
    decoder->request_sample_fmt = AV_SAMPLE_FMT_FLTP;
    for (unsigned i = 0; i < file->nb_streams; i++) if (int(i) != index) file->streams[i]->discard = AVDISCARD_ALL;
    std::fill(parts, parts + count, 0.f);
    const double length = double(file->duration) / AV_TIME_BASE, start = file->start_time == AV_NOPTS_VALUE ? 0 : double(file->start_time) / AV_TIME_BASE;
    const double base = av_q2d(file->streams[index]->time_base);
    Packet packet(av_packet_alloc());
    Frame frame(av_frame_alloc());
    const auto value = [](const AVFrame *f, int i) -> float {
        switch (f->format) {
            case AV_SAMPLE_FMT_FLT: return reinterpret_cast<const float *>(f->data[0])[i * f->ch_layout.nb_channels];
            case AV_SAMPLE_FMT_FLTP: return reinterpret_cast<const float *>(f->data[0])[i];
            case AV_SAMPLE_FMT_S16: return reinterpret_cast<const int16_t *>(f->data[0])[i * f->ch_layout.nb_channels] / 32768.f;
            case AV_SAMPLE_FMT_S16P: return reinterpret_cast<const int16_t *>(f->data[0])[i] / 32768.f;
            case AV_SAMPLE_FMT_S32: return float(reinterpret_cast<const int32_t *>(f->data[0])[i * f->ch_layout.nb_channels] / 2147483648.);
            case AV_SAMPLE_FMT_S32P: return float(reinterpret_cast<const int32_t *>(f->data[0])[i] / 2147483648.);
            default: return 0;
        }
    };
    for (bool at_end = false; !*stop;) {
        const int error = avcodec_receive_frame(decoder.get(), frame.get());
        if (error == 0) {
            const double at = frame->best_effort_timestamp == AV_NOPTS_VALUE ? 0 : double(frame->best_effort_timestamp) * base - start;
            for (int i = 0; i < frame->nb_samples; i += 4) {
                const int part = int((at + double(i) / frame->sample_rate) / length * count);
                if (part >= 0 && part < count) parts[part] = std::max(parts[part], std::min(1.f, std::fabs(value(frame.get(), i))));
            }
            continue;
        }
        if (error != AVERROR(EAGAIN) || at_end) break;
        if (av_read_frame(file.get(), packet.get()) < 0) { at_end = true; avcodec_send_packet(decoder.get(), nullptr); continue; }
        if (packet->stream_index == index) avcodec_send_packet(decoder.get(), packet.get());
        av_packet_unref(packet.get());
    }
    return !*stop;
}
