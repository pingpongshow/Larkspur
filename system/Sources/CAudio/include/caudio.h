#pragma once
#include <stdbool.h>
#include <stdint.h>

// Speakers and microphones, and how loud they are. The sound server is asked
// on a thread of its own, so that nothing here ever waits for it.

typedef struct {
    uint32_t index;
    char name[256];  // Stays the same from one day to the next.
    char title[256]; // For people.
    char kind[64];   // Such as speaker, headphones, hdmi or bluetooth.
    double volume;   // 1 is full.
    bool muted;
    bool is_default;
} ca_device;

// Returns a file that can be read whenever something has changed, or -1.
int ca_start(void);
// Call once it can be read.
void ca_seen(void);
// Whether the sound server answers.
bool ca_is_connected(void);
// Copies at most `most` devices and returns how many there are.
int ca_devices(bool inputs, ca_device *out, int most);
void ca_set_volume(bool input, uint32_t index, double volume);
void ca_set_muted(bool input, uint32_t index, bool muted);
void ca_set_default(bool input, const char *name);
// Whether any app listens to a microphone now.
bool ca_is_recording(void);
