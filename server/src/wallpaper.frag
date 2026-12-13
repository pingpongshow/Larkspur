precision highp float;
uniform float alpha;
uniform vec2 size;
varying vec2 v_coords;
uniform vec4 params;
#if defined(DEBUG_FLAGS)
uniform float tint;
#endif

void main() {
    vec2 uv = v_coords;
    float ridge1 = 0.62 + 0.08 * sin(uv.x * 4.0 + 0.6) + 0.03 * sin(uv.x * 9.0);
    float ridge2 = 0.78 + 0.06 * sin(uv.x * 5.0 + 2.4);
    vec3 color = mix(vec3(0.16, 0.24, 0.45), vec3(0.95, 0.66, 0.52), smoothstep(0.0, 0.75, uv.y));
    float px = 1.5 / size.y;
    color = mix(color, mix(vec3(0.42, 0.36, 0.55), vec3(0.30, 0.28, 0.48), uv.y), smoothstep(-px, px, uv.y - ridge1));
    color = mix(color, mix(vec3(0.20, 0.22, 0.40), vec3(0.10, 0.12, 0.25), uv.y), smoothstep(-px, px, uv.y - ridge2));
    gl_FragColor = vec4(color, 1.0) * alpha;
}
