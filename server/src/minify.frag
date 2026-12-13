#version 100

//_DEFINES_

#if defined(EXTERNAL)
#extension GL_OES_EGL_image_external : require
#endif

precision highp float;
#if defined(EXTERNAL)
uniform samplerExternalOES tex;
#else
uniform sampler2D tex;
#endif

uniform float alpha;
varying vec2 v_coords;
// Size of one screen pixel in texture coordinates, and samples across it.
uniform vec2 pixel;
uniform float taps;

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
    gl_FragColor = color * alpha;
}
