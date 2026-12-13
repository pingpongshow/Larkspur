// Halves the size. Each pixel averages 4x4 texels, so that fine detail such as
// text does not flicker when it moves.
void main() {
    vec2 at = v_coords * extent.xy;
    gl_FragColor = 0.25 * (pick(at + vec2(-1.0, -1.0)) + pick(at + vec2(1.0, -1.0))
                         + pick(at + vec2(-1.0, 1.0)) + pick(at + vec2(1.0, 1.0)));
}
