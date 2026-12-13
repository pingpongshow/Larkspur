precision highp float;
uniform float alpha;
uniform vec2 size;
varying vec2 v_coords;
// x: screen pixels per unit, y: strength, z: corner radius, w: how far it reaches, 1 for a window
uniform vec4 params;
#if defined(DEBUG_FLAGS)
uniform float tint;
#endif

// Keep MARGIN in step with SHADOW_MARGIN in render.rs.
const float MARGIN = 60.0;

float box(vec2 p, vec2 half_size, float r) {
    vec2 q = abs(p) - half_size + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float falloff(float d, float blur) {
    float x = clamp(1.0 - d / blur, 0.0, 1.0);
    return x * x * x;
}

void main() {
    float RADIUS = params.z;
    float reach = params.w;
    // Work in window units, so a shrunken window casts a shrunken shadow.
    vec2 area = size / params.x;
    vec2 p = v_coords * area - area * 0.5;
    vec2 half_size = area * 0.5 - MARGIN;
    // Start fading inside the window edge; otherwise the offset leaves a flat band.
    float ambient = falloff(box(p - vec2(0.0, 14.0 * reach), half_size, RADIUS) + 20.0 * reach, 66.0 * reach) * 0.62;
    float contact = falloff(box(p, half_size, RADIUS), 6.0) * 0.16;
    // Never darken what is underneath the window itself.
    float outside = smoothstep(-1.0, 0.0, box(p, half_size, RADIUS) * params.x);
    gl_FragColor = vec4(0.0, 0.0, 0.0, (ambient * params.y + contact) * outside * alpha);
}
