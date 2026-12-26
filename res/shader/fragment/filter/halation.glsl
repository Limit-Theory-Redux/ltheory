#include fragment
#include math

// Halation, added to the frame before the tone curve: strong light goes through a film's layers, comes back from
// its base a little to the side, and marks the layers from behind. It meets the red-sensitive one first, spread
// widest, and little of it reaches the green one: a red rim that turns orange close to the light.
#group 2
layout(std140) uniform Params {
    vec2 radius;      // how far it spreads, uv
    float strength;
    float exposure;   // the tone curve's
    float threshold;  // exposed light from which it shows
    float most;       // the most light it takes from one place, exposed
};
#group 3
uniform sampler2D src;   // the frame's light, downsampled

const int TAPS = 32;
const float GOLDEN_ANGLE = 2.39996323;

// The light past the threshold, exposed, at most `most`
vec3 strong(vec2 at) {
    vec3 c = max(texture(src, at).rgb, vec3(0.0)) * exposure;
    float m = max(c.r, max(c.g, c.b));
    float over = max(m - threshold, 0.0);
    return m > 1e-4 ? c / m * (over * most / (over + most)) : vec3(0.0);
}

void main() {
    float red = 0.0, green = 0.0, reds = 0.0, greens = 0.0;
    for (int i = 0; i < TAPS; i++) {
        float r2 = (float(i) + 0.5) / float(TAPS);
        float a = float(i) * GOLDEN_ANGLE;
        vec3 c = strong(uv + vec2(cos(a), sin(a)) * sqrt(r2) * radius);
        // What reaches the layers from behind is mostly the red of the light, less of the rest
        float light = 0.6 * c.r + 0.3 * c.g + 0.1 * c.b;
        float wr = exp(-2.2 * r2), wg = exp(-9.0 * r2);
        red += light * wr;
        reds += wr;
        green += light * wg;
        greens += wg;
    }
    vec3 back = vec3(red / reds, 0.24 * green / greens, 0.02 * green / greens);
    outColor = vec4(back * strength / max(exposure, 1e-4), 1.0);
}
