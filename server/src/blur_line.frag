// A Gaussian blur in one direction, reading two texels with each sample.
uniform vec2 direction;
uniform float sigma;

float weight(float x) {
    return exp(-0.5 * x * x / (sigma * sigma));
}

void main() {
    vec2 at = v_coords * extent.xy;
    vec4 sum = pick(at);
    float total = 1.0;
    for (int i = 1; i < 14; i += 2) {
        float x = float(i);
        if (x > 2.6 * sigma + 1.0) break;
        float a = weight(x), b = weight(x + 1.0);
        vec2 offset = direction * (x + b / (a + b));
        sum += (a + b) * (pick(at + offset) + pick(at - offset));
        total += 2.0 * (a + b);
    }
    gl_FragColor = sum / total;
}
