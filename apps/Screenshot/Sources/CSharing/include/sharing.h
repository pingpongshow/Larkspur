#pragma once
#include <stdbool.h>
#include <stdint.h>

/// A picture that changes, which PipeWire passes on to another program.
typedef struct Share Share;
/// `changed` runs on a thread of its own: 1 somebody looks, 0 nobody does, -1 it has ended.
Share *share_start(const char *name, int width, int height, void (*changed)(void *data, int state), void *data);
/// The number that the other program finds it by, or 0 if that fails. Waits for it, at most three seconds.
uint32_t share_node(Share *share);
/// Four bytes for each pixel: blue, green, red, and one that means nothing. It is copied.
void share_frame(Share *share, const void *pixels, int width, int height);
/// The same picture again, for somebody who came later.
void share_again(Share *share);
void share_stop(Share *share);
