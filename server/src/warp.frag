#version 100

//_DEFINES_

#if defined(EXTERNAL)
#extension GL_OES_EGL_image_external : require
#endif

// A window on its way into the Dock: its sides bend towards the place there, and
// then it slides along them.
precision highp float;
#if defined(EXTERNAL)
uniform samplerExternalOES tex;
#else
uniform sampler2D tex;
#endif

uniform float alpha;
varying vec2 v_coords;
// All of these see the way to the Dock as down, wherever it is.
// The size of what is drawn, in pixels, and the edge of the Dock: 0 bottom, 1 right, 2 left.
uniform vec3 area;
// The window and its place in the Dock: from and to across, then from and to along the way.
uniform vec4 window;
uniform vec4 slot;
// How far the sides are bent, the near end has come, and the far end.
uniform vec3 stage;
// Where the window is in its picture, and the size of it there in pixels.
uniform vec4 crop;
uniform vec2 pixels;

#if defined(DEBUG_FLAGS)
uniform float tint;
#endif

void main() {
    vec2 p = v_coords * area.xy;
    if (area.z > 1.5) p = vec2(p.y, area.x - p.x);
    else if (area.z > 0.5) p = p.yx;

    float way = clamp((p.y - window.z) / max(slot.z - window.z, 1.0), 0.0, 1.0);
    float bend = way * way * (3.0 - 2.0 * way) * stage.x;
    float left = mix(window.x, slot.x, bend), right = mix(window.y, slot.y, bend);
    float far = mix(window.z, slot.z, stage.z), near = mix(window.w, slot.w, stage.y);
    float inside = clamp(min(p.x - left, right - p.x) + 0.5, 0.0, 1.0) * clamp(min(p.y - far, near - p.y) + 0.5, 0.0, 1.0);
    if (inside <= 0.0) {
        gl_FragColor = vec4(0.0);
        return;
    }
    vec2 size = vec2(max(right - left, 1.0), max(near - far, 1.0));
    vec2 at = (p - vec2(left, far)) / size;
    // Average all that falls into this pixel, as in minify.frag.
    vec2 taps = clamp(ceil(pixels / size), 1.0, 8.0);
    vec4 color = vec4(0.0);
    for (int y = 0; y < 8; y++) {
        if (float(y) >= taps.y) break;
        for (int x = 0; x < 8; x++) {
            if (float(x) >= taps.x) break;
            vec2 offset = (vec2(float(x), float(y)) + 0.5) / taps - 0.5;
            vec2 from = clamp(at + offset / size, 0.0, 1.0);
            if (area.z > 1.5) from = vec2(1.0 - from.y, from.x);
            else if (area.z > 0.5) from = from.yx;
            color += texture2D(tex, crop.xy + from * crop.zw);
        }
    }
    gl_FragColor = color / (taps.x * taps.y) * inside * alpha;
}
