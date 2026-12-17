#pragma once
/* Plays films and sound: files are read and decoded with FFmpeg's libraries on
 * threads of their own, and heard through PulseAudio or PipeWire. Nothing here
 * waits, except where it says so. */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/* ---- A file ---- */

typedef struct cm_source cm_source;
/* Waits for the disk or the network, so call it on another thread. On failure
 * `problem` gets words about it. Only with `remote` may it lead to the network. */
cm_source *cm_source_open(const char *path, bool remote, char *problem, size_t size);
/* Only for one that no player has taken. */
void cm_source_close(cm_source *);

typedef struct {
    /* In seconds, 0 if nobody knows, as with a live broadcast. */
    double duration;
    bool has_video, has_audio;
    /* As it is to be seen: turned, and with square pixels. */
    int32_t width, height;
    double frame_rate;
    int64_t bit_rate, size;
    int32_t sample_rate, channels;
    /* Short names, such as "h264". */
    char container[48], video_codec[32], audio_codec[32];
} cm_about;
cm_about cm_source_about(const cm_source *);
/* A word that the file has about itself, such as "title" or "album_artist". NULL without. */
const char *cm_source_tag(const cm_source *, const char *key);
/* All of them: calls back with each name and value. */
void cm_source_tags(const cm_source *, void *with, void (*each)(void *with, const char *key, const char *value));
/* The picture that a song or film brings along, as a JPEG or PNG file. */
const uint8_t *cm_source_cover(const cm_source *, size_t *size);

typedef struct {
    /* 'a' for sound, 's' for text. */
    char kind;
    int32_t index;
    char language[16], title[96];
    bool is_default, is_forced;
} cm_track;
int32_t cm_source_tracks(const cm_source *, cm_track *, int32_t most);
typedef struct { double start, end; char title[128]; } cm_chapter;
int32_t cm_source_chapters(const cm_source *, cm_chapter *, int32_t most);
/* Texts of a film from a file of their own, such as SRT. It may
 * play already. Waits for the disk. */
bool cm_source_add_texts(cm_source *, const char *path, const char *language);
/* How much louder it is to be, in decibels. Before it plays. */
void cm_source_set_gain(cm_source *, double decibels);

/* ---- Pictures of a film ---- */

/* A plane that stays on the graphics chip, as the kernel hands it around. */
typedef struct {
    int32_t fd;
    uint32_t format, offset, pitch;
    uint64_t modifier;
} cm_shared_plane;
typedef struct {
    const uint8_t *planes[3];
    size_t strides[3];
    int32_t width, height, down_x, down_y, matrix;
    bool is_full_range;
    int32_t turns;
    /* 0 as usual, 1 PQ or 2 HLG (films in HDR), and the brightest in nits, 0 if not known. */
    int32_t transfer;
    float peak;
    /* `planes` hold 16 bits a sample instead of 8. */
    bool is_deep;
    /* When it is seen. */
    double time;
    /* To be given to cm_frame_release, on any thread. */
    void *owner;
    /* Then there are no `planes` yet, and the light and the colour are here. */
    bool is_shared;
    cm_shared_plane shared[2];
} cm_frame;
void cm_frame_release(void *owner);
/* Fetches a shared one into memory, and sets `planes` and what belongs to them. It waits. */
bool cm_frame_load(void *owner, cm_frame *);
/* Whether pictures that the chip decoded may stay there. Not unless somebody says so. */
void cm_share_frames(bool);

/* Single pictures, for small previews. This one waits: use it on another thread. */
typedef struct cm_stills cm_stills;
cm_stills *cm_stills_open(const char *path);
/* With `exact` the one at that moment, else a near one that is found faster. It
 * is made smaller to fit into `most` pixels in both directions. */
bool cm_stills_take(cm_stills *, double time, bool exact, int32_t most, cm_frame *);
void cm_stills_close(cm_stills *);
/* The loudest moments of the sound in each of `count` parts, from 0 to 1, for
 * drawing it. Reads the whole file; `stop` ends it early. */
bool cm_loudness(const char *path, float *parts, int32_t count, const volatile bool *stop);

/* ---- Playing ---- */

typedef struct cm_player cm_player;
/* `name` is for the list of what plays. */
cm_player *cm_player_create(const char *name);
void cm_player_destroy(cm_player *);
/* Can be read when there is news: ask for the state and for pictures then. */
int cm_player_fd(const cm_player *);
void cm_player_seen(cm_player *);

/* Takes the file, which may be NULL. */
void cm_player_load(cm_player *, cm_source *, double at, bool play);
/* What follows without any gap. Takes the file; NULL forgets the one before. */
void cm_player_set_next(cm_player *, cm_source *);
void cm_player_play(cm_player *, bool play);
void cm_player_seek(cm_player *, double time);
/* To the next picture, or the one before. Only while it stands still. */
void cm_player_step(cm_player *, bool forward);
/* 1 is as it was made. Voices keep their pitch. */
void cm_player_set_rate(cm_player *, double rate);
/* From 0 to 1. */
void cm_player_set_volume(cm_player *, double volume);
/* Ten bands from 32 Hz to 16 kHz and a preamp, in decibels from -12 to 12. */
void cm_player_set_equalizer(cm_player *, bool on, double preamp, const double *bands);
/* The same on interleaved stereo, from nothing before: for tests. */
void cm_equalize(bool on, double preamp, const double *bands, float *samples, size_t frames);
/* -1 for no text. */
void cm_player_choose(cm_player *, char kind, int32_t index);
int32_t cm_player_chosen(cm_player *, char kind);

typedef struct {
    /* The file that is heard now: the one before until the last of it was heard. */
    const cm_source *source;
    double position, duration;
    bool is_playing;
    /* Everything was shown and heard. */
    bool has_ended;
    /* It would play, but has to wait for the file. */
    bool is_waiting;
    /* There is nothing to be heard with, such as without any sound service. */
    bool is_silent;
} cm_state;
cm_state cm_player_state(cm_player *);
/* The picture for now, if it is another one than the last. `next` is how many
 * seconds there are until the one after it, or negative if nobody knows yet:
 * then there will be news. */
bool cm_player_take(cm_player *, cm_frame *, double *next);
/* The text for now. `next` as above, for when it changes. */
size_t cm_player_text(cm_player *, char *text, size_t size);

#ifdef __cplusplus
}
#endif
