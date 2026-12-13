// Draws a blurred picture as a tinted sheet with rounded corners.

// Turns texels into screen pixels from the top left of the sheet.
uniform vec4 to_sheet;
uniform vec2 sheet;
// Corner radii: top left, top right, bottom right, bottom left.
uniform vec4 corners;
uniform vec4 colour;
uniform vec4 edge;
uniform float saturation;

// Enlarges without showing the texels, using a cubic B-spline.
vec3 smooth_pick(vec2 at) {
    vec2 base = floor(at - 0.5) + 0.5;
    vec2 f = at - base;
    vec2 f2 = f * f, f3 = f2 * f;
    vec2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0;
    vec2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
    vec2 w3 = f3 / 6.0;
    vec2 w2 = 1.0 - w0 - w1 - w3;
    vec2 low = w0 + w1, high = w2 + w3;
    vec2 a = base - 1.0 + w1 / low, b = base + 1.0 + w3 / high;
    return low.y * (low.x * pick(a).rgb + high.x * pick(vec2(b.x, a.y)).rgb)
         + high.y * (low.x * pick(vec2(a.x, b.y)).rgb + high.x * pick(b).rgb);
}

float noise(vec2 p) {
    return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

void main() {
    vec2 texel = v_coords * extent.xy;
    vec3 color = smooth_pick(texel);
    float grey = dot(color, vec3(0.2126, 0.7152, 0.0722));
    color = clamp(mix(vec3(grey), color, saturation), 0.0, 1.0);
    color = mix(color, colour.rgb, colour.a);

    vec2 p = texel * to_sheet.xy + to_sheet.zw - sheet * 0.5;
    vec2 side = p.y < 0.0 ? corners.xy : corners.wz;
    float radius = p.x < 0.0 ? side.x : side.y;
    vec2 q = abs(p) - sheet * 0.5 + radius;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    color = mix(color, edge.rgb, edge.a * clamp(d + 1.5, 0.0, 1.0));

    // A trace of noise hides the steps between the screen's 256 shades.
    color += (noise(gl_FragCoord.xy) - 0.5) / 255.0;
    float inside = radius > 0.0 ? clamp(0.5 - d, 0.0, 1.0) : 1.0;
    gl_FragColor = vec4(color, 1.0) * inside * alpha;
}
