/*
 * Larkspur terminal: the program that runs in a terminal, and the grid of
 * characters it writes. Drawing and keys are up to the caller.
 *
 * All functions for one terminal must be called from one thread. Line 0 is the
 * first one of the screen that programs write to; those in the history are
 * negative. Colours are 0xAARRGGBB.
 */
#ifndef LARKSPUR_TERMINAL_H
#define LARKSPUR_TERMINAL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if defined(__cplusplus)
extern "C" {
#endif

typedef struct lt_terminal lt_terminal;

enum {
    LT_BOLD = 1, LT_ITALIC = 2, LT_DIM = 4, LT_STRIKE = 8, LT_WIDE = 16,
    /* More characters belong to it: see lt_combining. */
    LT_COMBINING = 32,
    LT_LINK = 64, LT_SELECTED = 128,
    /* Found by a search; the second is the one it is at. */
    LT_MATCH = 256, LT_CURRENT_MATCH = 512,
    LT_UNDERLINE = 1024, LT_DOUBLE_UNDERLINE = 2048, LT_CURLY_UNDERLINE = 4096, LT_DOTTED_UNDERLINE = 8192, LT_DASHED_UNDERLINE = 16384,
};

typedef struct {
    uint32_t character;  /* 0 if there is nothing to draw. */
    uint32_t color;
    uint32_t background; /* 0 for that of the window. */
    uint32_t underline;
    uint32_t flags;
} lt_cell;

typedef enum { LT_CURSOR_BLOCK, LT_CURSOR_UNDERLINE, LT_CURSOR_BAR, LT_CURSOR_HOLLOW, LT_CURSOR_HIDDEN } lt_cursor_shape;

typedef struct {
    int32_t columns, lines;
    int32_t history;       /* How many lines lie above. */
    uint64_t dropped;      /* How many were given up at its top, since the start. */
    int32_t cursor_column, cursor_line;
    int32_t cursor_shape;
    bool cursor_blinks;
    uint32_t cursor_color; /* 0 for the usual one. */
    uint32_t modes;        /* LT_MODE_... */
} lt_state;

enum {
    LT_MODE_APP_CURSOR = 1, LT_MODE_APP_KEYPAD = 2, LT_MODE_PASTE = 4,
    LT_MODE_FOCUS = 8, LT_MODE_ALTERNATE = 16, LT_MODE_ALTERNATE_SCROLL = 32,
    LT_MODE_MOUSE_CLICK = 64, LT_MODE_MOUSE_DRAG = 128, LT_MODE_MOUSE_MOTION = 256, LT_MODE_MOUSE_SGR = 512, LT_MODE_MOUSE_UTF8 = 1024,
    /* The keyboard protocol of kitty. */
    LT_MODE_KEYS_DISAMBIGUATE = 1 << 16, LT_MODE_KEYS_EVENTS = 1 << 17, LT_MODE_KEYS_ALTERNATES = 1 << 18,
    LT_MODE_KEYS_ALL = 1 << 19, LT_MODE_KEYS_TEXT = 1 << 20,
};

/* 0 to 15, then the usual text, background and cursor. */
#define LT_PALETTE 19

lt_terminal *lt_create(int32_t columns, int32_t lines, int32_t history);
void lt_destroy(lt_terminal *);
void lt_set_palette(lt_terminal *, const uint32_t colors[LT_PALETTE]);
void lt_set_cursor(lt_terminal *, lt_cursor_shape, bool blinks);
void lt_set_history(lt_terminal *, int32_t lines);
void lt_resize(lt_terminal *, int32_t columns, int32_t lines, int32_t cell_width, int32_t cell_height);

/* Starts a program on a line of its own. `argv` ends with NULL; `name` is what
 * it is told it is called, such as -bash for a login shell. Returns false and
 * sets errno if that fails. */
bool lt_start(lt_terminal *, const char *path, const char *name, const char *const *argv, const char *const *env, const char *folder);
int32_t lt_process(const lt_terminal *);
/* To wait for output on, or -1. */
int32_t lt_handle(const lt_terminal *);
/* Takes what was written meanwhile, up to a limit. 1: there may be more at once,
 * 0: all taken, -1: the other side has closed. */
int32_t lt_read(lt_terminal *);
/* Sends input. What does not fit waits; call lt_flush again while it says true. */
void lt_write(lt_terminal *, const char *bytes, size_t length);
bool lt_flush(lt_terminal *);
/* After -1: how it ended, as from waitpid, or -1 if it still runs. */
int32_t lt_wait(lt_terminal *);
/* The process in front, such as the editor that the shell started, or 0. */
int32_t lt_foreground(const lt_terminal *);
/* Some programs write a screenful in several parts and ask to wait for the last
 * one. Milliseconds until it has to be shown anyway, or -1. Call lt_read then. */
int32_t lt_synchronizing(lt_terminal *);

/* For output that comes from elsewhere, and for tests. */
void lt_feed(lt_terminal *, const char *bytes, size_t length);

lt_state lt_get_state(const lt_terminal *);
/* Fills in one line. Returns the number of cells. */
int32_t lt_line(const lt_terminal *, int32_t line, lt_cell *cells, int32_t limit);
/* The characters after the first one. Returns how many. */
int32_t lt_combining(const lt_terminal *, int32_t line, int32_t column, uint32_t *characters, int32_t limit);
/* Whether this line goes on in the next one. */
bool lt_wraps(const lt_terminal *, int32_t line);
/* Which lines of the screen changed since the last call, as bytes of 0 or 1.
 * Returns 0 for none, 1 for those, 2 for everything, with the history. */
int32_t lt_take_changes(lt_terminal *, uint8_t *lines, int32_t limit);
/* The lines that can be seen, in which matches of a search are marked. */
void lt_set_view(lt_terminal *, int32_t first, int32_t last);

void lt_clear_history(lt_terminal *);

typedef enum { LT_SELECT_CHARACTERS, LT_SELECT_WORDS, LT_SELECT_LINES, LT_SELECT_BLOCK } lt_select;
/* `after` is whether the point is in the right half of the character. */
void lt_select_begin(lt_terminal *, lt_select, int32_t line, int32_t column, bool after);
void lt_select_to(lt_terminal *, int32_t line, int32_t column, bool after);
void lt_select_all(lt_terminal *);
void lt_select_none(lt_terminal *);
bool lt_has_selection(const lt_terminal *);

/* Texts belong to the terminal, and last until the next one is asked for.
 * NULL for none. */
const char *lt_selected_text(lt_terminal *);
/* All there is, with the history. */
const char *lt_all_text(lt_terminal *);
/* The address behind a cell: one that the program named, or one that is
 * written there. `columns` and `lines` get its first and last cell. */
const char *lt_link(lt_terminal *, int32_t line, int32_t column, int32_t columns[2], int32_t lines[2]);

/* Looks for text and finds the last one that can be seen, or before that, or
 * anywhere. An empty one ends it. Returns whether there is any. */
bool lt_find(lt_terminal *, const char *text, bool case_sensitive);
/* Goes to the next one, up or down, and round at the end. */
bool lt_find_next(lt_terminal *, bool up);
/* The first and last line of the one it is at. */
bool lt_found(const lt_terminal *, int32_t lines[2]);

typedef enum { LT_EVENT_NONE, LT_EVENT_TITLE, LT_EVENT_BELL, LT_EVENT_COPY } lt_event;
/* What the program asked for since the last call; repeat until there is none.
 * `text` gets the new title, or NULL for the usual one, or what to copy. */
lt_event lt_next_event(lt_terminal *, const char **text);

#if defined(__cplusplus)
}
#endif
#endif
