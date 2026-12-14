#pragma once
#include <wayland-client.h>
#include "xdg-shell-client-protocol.h"
#include "cursor-shape-v1-client-protocol.h"
#include "alpha-modifier-v1-client-protocol.h"
#include "fractional-scale-v1-client-protocol.h"
#include "idle-inhibit-unstable-v1-client-protocol.h"
#include "larkspur-app-v1-client-protocol.h"
#include "larkspur-capture-v1-client-protocol.h"
#include "larkspur-displays-v1-client-protocol.h"
#include "larkspur-lock-v1-client-protocol.h"
#include "larkspur-material-v1-client-protocol.h"
#include "larkspur-shell-v1-client-protocol.h"
#include "larkspur-window-v1-client-protocol.h"
#include "pointer-gestures-unstable-v1-client-protocol.h"
#include "text-input-unstable-v3-client-protocol.h"
#include "viewporter-client-protocol.h"
#include "xdg-activation-v1-client-protocol.h"
#include "xdg-foreign-unstable-v2-client-protocol.h"
#define namespace namespace_
#include "wlr-layer-shell-unstable-v1-client-protocol.h"
#undef namespace
#include "wlr-screencopy-unstable-v1-client-protocol.h"

// An anonymous shared memory file of the given size, or -1.
int cwl_shared_memory(size_t size);
// A pipe whose ends close on exec. Returns 0 on success.
int cwl_pipe(int fds[2]);
// A timer of the computer's clock. It is readable when the time comes, and when
// somebody sets the clock. `seconds` since 1970; 0 for never.
int cwl_wake_open(void);
void cwl_wake_set(int fd, double seconds);
// A file that becomes readable when a process ends, or -1.
int cwl_process_watch(int pid);

// Wayland keeps these pointers, so Swift must not take the address of a copy.
#define CWL_INTERFACE(name) \
    static inline const struct wl_interface *cwl_##name(void) { return &name##_interface; }
CWL_INTERFACE(wl_compositor)
CWL_INTERFACE(wl_shm)
CWL_INTERFACE(wl_seat)
CWL_INTERFACE(wl_data_device_manager)
CWL_INTERFACE(xdg_wm_base)
CWL_INTERFACE(xdg_activation_v1)
CWL_INTERFACE(zxdg_exporter_v2)
CWL_INTERFACE(zxdg_importer_v2)
CWL_INTERFACE(larkspur_app_manager_v1)
CWL_INTERFACE(larkspur_capture_v1)
CWL_INTERFACE(zwlr_screencopy_manager_v1)
CWL_INTERFACE(larkspur_displays_v1)
CWL_INTERFACE(larkspur_lock_v1)
CWL_INTERFACE(larkspur_material_manager_v1)
CWL_INTERFACE(larkspur_shell_v1)
CWL_INTERFACE(larkspur_window_manager_v1)
CWL_INTERFACE(wl_output)
CWL_INTERFACE(zwlr_layer_shell_v1)
CWL_INTERFACE(zwp_idle_inhibit_manager_v1)
CWL_INTERFACE(wp_viewporter)
CWL_INTERFACE(wp_alpha_modifier_v1)
CWL_INTERFACE(wp_fractional_scale_manager_v1)
CWL_INTERFACE(wp_cursor_shape_manager_v1)
CWL_INTERFACE(zwp_text_input_manager_v3)
CWL_INTERFACE(zwp_pointer_gestures_v1)
