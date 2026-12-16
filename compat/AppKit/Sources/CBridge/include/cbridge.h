#pragma once
// Functions that Foundation and libdispatch export for CoreFoundation's run loop.
// AppKit uses them to run the main queue and Foundation's timers inside
// LarkspurKit's event loop, as an AppKit app expects.

int _dispatch_get_main_queue_handle_4CF(void);
void _dispatch_main_queue_callback_4CF(void *message);

typedef const void *cb_run_loop;
typedef const void *cb_string;
cb_run_loop CFRunLoopGetMain(void);
double CFRunLoopGetNextTimerFireDate(cb_run_loop, cb_string mode);
double CFAbsoluteTimeGetCurrent(void);
extern const cb_string kCFRunLoopDefaultMode;
