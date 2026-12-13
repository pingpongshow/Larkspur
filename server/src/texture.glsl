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
#if defined(DEBUG_FLAGS)
uniform float tint;
#endif

// Size of the texture, and how much of it holds a picture, in texels.
uniform vec4 extent;

// Reads the picture, repeating its edge outside it.
vec4 pick(vec2 at) {
    return texture2D(tex, clamp(at, vec2(0.5), extent.zw - 0.5) / extent.xy);
}
