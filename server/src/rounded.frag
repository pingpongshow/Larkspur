#version 100

//_DEFINES_

#if defined(EXTERNAL)
#extension GL_OES_EGL_image_external : require
#endif

// As minify.frag, and also cuts the content to a window with round corners.
precision highp float;
#if defined(EXTERNAL)
uniform samplerExternalOES tex;
#else
uniform sampler2D tex;
#endif

uniform float alpha;
varying vec2 v_coords;
uniform vec2 pixel;
uniform float taps;
// Turns texture coordinates into pixels from the window's top left.
uniform vec4 to_window;
uniform vec2 window;
// The radius at the bottom, and the width of the edge, in pixels.
uniform vec2 shape;
uniform vec4 edge;

#if defined(DEBUG_FLAGS)
uniform float tint;
#endif

void main() {
    vec4 color = vec4(0.0);
    for (int y = 0; y < 8; y++) {
        if (float(y) >= taps) break;
        for (int x = 0; x < 8; x++) {
            if (float(x) >= taps) break;
            vec2 offset = (vec2(float(x), float(y)) + 0.5) / taps - 0.5;
            color += texture2D(tex, v_coords + offset * pixel);
        }
    }
    color /= taps * taps;
#if defined(NO_ALPHA)
    color.a = 1.0;
#endif
    vec2 p = v_coords * to_window.xy + to_window.zw - window * 0.5;
    // The title bar has the top corners.
    float radius = p.y > 0.0 ? shape.x : 0.0;
    vec2 q = abs(p) - window * 0.5 + radius;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    // Nothing at the top, where the content goes on into the title bar.
    float rim = p.y < 0.0 && q.y - radius > q.x - radius ? 0.0 : clamp(d + shape.y + 0.5, 0.0, 1.0) * edge.a;
    color.rgb = mix(color.rgb, edge.rgb * color.a, rim);
    gl_FragColor = color * clamp(0.5 - d, 0.0, 1.0) * alpha;
}
