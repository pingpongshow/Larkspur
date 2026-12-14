#include "sharing.h"

#include <pipewire/pipewire.h>
#include <spa/buffer/meta.h>
#include <spa/param/video/format-utils.h>
#include <spa/pod/builder.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

struct Share {
    struct pw_thread_loop *loop;
    struct pw_stream *stream;
    struct spa_hook listener;
    void (*changed)(void *, int);
    void *data;
    // All of this only with the loop locked.
    uint8_t *pixels;
    int width, height;             // of the pixels
    int agreed_width, agreed_height; // of the buffers
    uint64_t count;
    bool is_streaming, has_failed, is_over;
};

static const struct spa_pod *offer(struct spa_pod_builder *b, int width, int height) {
    return spa_pod_builder_add_object(b, SPA_TYPE_OBJECT_Format, SPA_PARAM_EnumFormat,
        SPA_FORMAT_mediaType, SPA_POD_Id(SPA_MEDIA_TYPE_video), SPA_FORMAT_mediaSubtype, SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
        SPA_FORMAT_VIDEO_format, SPA_POD_CHOICE_ENUM_Id(3, SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRA),
        SPA_FORMAT_VIDEO_size, SPA_POD_Rectangle(&SPA_RECTANGLE(width, height)),
        // It comes when something changes.
        SPA_FORMAT_VIDEO_framerate, SPA_POD_Fraction(&SPA_FRACTION(0, 1)),
        SPA_FORMAT_VIDEO_maxFramerate, SPA_POD_CHOICE_RANGE_Fraction(&SPA_FRACTION(30, 1), &SPA_FRACTION(1, 1), &SPA_FRACTION(60, 1)));
}
static void send(Share *s) {
    if (!s->is_streaming || !s->pixels || s->width != s->agreed_width || s->height != s->agreed_height) return;
    struct pw_buffer *buffer = pw_stream_dequeue_buffer(s->stream);
    if (!buffer) return; // Nobody has taken the last ones yet.
    struct spa_data *to = &buffer->buffer->datas[0];
    size_t row = (size_t)s->width * 4, size = row * s->height;
    if (!to->data || to->maxsize < size) { pw_stream_queue_buffer(s->stream, buffer); return; }
    memcpy(to->data, s->pixels, size);
    *to->chunk = (struct spa_chunk){ .offset = 0, .size = size, .stride = row, .flags = 0 };
    struct spa_meta_header *header = spa_buffer_find_meta_data(buffer->buffer, SPA_META_Header, sizeof *header);
    if (header) {
        struct timespec now;
        clock_gettime(CLOCK_MONOTONIC, &now);
        *header = (struct spa_meta_header){ .pts = SPA_TIMESPEC_TO_NSEC(&now), .seq = s->count };
    }
    s->count++;
    pw_stream_queue_buffer(s->stream, buffer);
    if (pw_stream_is_driving(s->stream)) pw_stream_trigger_process(s->stream);
}
static void state_changed(void *data, enum pw_stream_state old, enum pw_stream_state now, const char *error) {
    Share *s = data;
    if (s->is_over) return;
    s->is_streaming = now == PW_STREAM_STATE_STREAMING;
    if (now == PW_STREAM_STATE_ERROR || (now == PW_STREAM_STATE_UNCONNECTED && old != now)) s->has_failed = true;
    if (s->is_streaming) send(s);
    if (s->has_failed) s->changed(s->data, -1); else if (old == PW_STREAM_STATE_STREAMING || s->is_streaming) s->changed(s->data, s->is_streaming);
    pw_thread_loop_signal(s->loop, false);
}
static void param_changed(void *data, uint32_t id, const struct spa_pod *param) {
    Share *s = data;
    if (id != SPA_PARAM_Format || !param) return;
    struct spa_video_info_raw info = { 0 };
    if (spa_format_video_raw_parse(param, &info) < 0) return;
    (void)(s->agreed_width = info.size.width), s->agreed_height = info.size.height;
    int row = s->agreed_width * 4;
    uint8_t memory[1024];
    struct spa_pod_builder b = SPA_POD_BUILDER_INIT(memory, sizeof memory);
    const struct spa_pod *params[2] = {
        spa_pod_builder_add_object(&b, SPA_TYPE_OBJECT_ParamBuffers, SPA_PARAM_Buffers,
            SPA_PARAM_BUFFERS_buffers, SPA_POD_CHOICE_RANGE_Int(4, 2, 8), SPA_PARAM_BUFFERS_blocks, SPA_POD_Int(1),
            SPA_PARAM_BUFFERS_size, SPA_POD_Int(row * s->agreed_height), SPA_PARAM_BUFFERS_stride, SPA_POD_Int(row),
            SPA_PARAM_BUFFERS_dataType, SPA_POD_CHOICE_FLAGS_Int(1 << SPA_DATA_MemFd)),
        spa_pod_builder_add_object(&b, SPA_TYPE_OBJECT_ParamMeta, SPA_PARAM_Meta,
            SPA_PARAM_META_type, SPA_POD_Id(SPA_META_Header), SPA_PARAM_META_size, SPA_POD_Int(sizeof(struct spa_meta_header))),
    };
    pw_stream_update_params(s->stream, params, 2);
}
static const struct pw_stream_events events = { PW_VERSION_STREAM_EVENTS, .state_changed = state_changed, .param_changed = param_changed };

Share *share_start(const char *name, int width, int height, void (*changed)(void *, int), void *data) {
    pw_init(NULL, NULL);
    Share *s = calloc(1, sizeof *s);
    *s = (Share){ .changed = changed, .data = data, .width = width, .height = height };
    s->loop = pw_thread_loop_new("sharing", NULL);
    if (!s->loop || pw_thread_loop_start(s->loop) < 0) { share_stop(s); return NULL; }
    pw_thread_loop_lock(s->loop);
    s->stream = pw_stream_new_simple(pw_thread_loop_get_loop(s->loop), name,
        pw_properties_new(PW_KEY_MEDIA_CLASS, "Video/Source", PW_KEY_NODE_DESCRIPTION, name, NULL), &events, s);
    uint8_t memory[1024];
    struct spa_pod_builder b = SPA_POD_BUILDER_INIT(memory, sizeof memory);
    const struct spa_pod *params[1] = { offer(&b, width, height) };
    int result = !s->stream ? -1 : pw_stream_connect(s->stream, PW_DIRECTION_OUTPUT, PW_ID_ANY, PW_STREAM_FLAG_DRIVER | PW_STREAM_FLAG_MAP_BUFFERS, params, 1);
    pw_thread_loop_unlock(s->loop);
    if (result < 0) { share_stop(s); return NULL; }
    return s;
}
uint32_t share_node(Share *s) {
    uint32_t id = SPA_ID_INVALID;
    struct timespec end;
    pw_thread_loop_lock(s->loop);
    pw_thread_loop_get_time(s->loop, &end, 3 * SPA_NSEC_PER_SEC);
    while (!s->has_failed && (id = pw_stream_get_node_id(s->stream)) == SPA_ID_INVALID)
        if (pw_thread_loop_timed_wait_full(s->loop, &end) < 0) break;
    pw_thread_loop_unlock(s->loop);
    return id == SPA_ID_INVALID || s->has_failed ? 0 : id;
}
void share_frame(Share *s, const void *pixels, int width, int height) {
    if (width < 1 || height < 1) return;
    pw_thread_loop_lock(s->loop);
    if (!s->pixels || width != s->width || height != s->height) {
        uint8_t *more = realloc(s->pixels, (size_t)width * height * 4);
        if (!more) { pw_thread_loop_unlock(s->loop); return; }
        s->pixels = more;
    }
    memcpy(s->pixels, pixels, (size_t)width * height * 4);
    if (width != s->width || height != s->height) {
        // A window has another size now. Both sides agree on it anew, and then it goes on.
        (void)(s->width = width), s->height = height;
        uint8_t memory[1024];
        struct spa_pod_builder b = SPA_POD_BUILDER_INIT(memory, sizeof memory);
        const struct spa_pod *params[1] = { offer(&b, width, height) };
        pw_stream_update_params(s->stream, params, 1);
    }
    send(s);
    pw_thread_loop_unlock(s->loop);
}
void share_again(Share *s) {
    pw_thread_loop_lock(s->loop);
    send(s);
    pw_thread_loop_unlock(s->loop);
}
void share_stop(Share *s) {
    if (!s) return;
    if (s->loop) {
        // Nobody is told about what we do ourselves.
        pw_thread_loop_lock(s->loop);
        s->is_over = true;
        if (s->stream) pw_stream_destroy(s->stream);
        pw_thread_loop_unlock(s->loop);
        pw_thread_loop_stop(s->loop);
        pw_thread_loop_destroy(s->loop);
    }
    free(s->pixels);
    free(s);
}
