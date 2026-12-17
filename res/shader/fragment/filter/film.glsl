#version 330

/* -- Film ------------------------------------------------------------------------
   The last touches of a photo or a cinematic shot, on the finished image: film
   grain, strongest in the mid-tones and new every frame (`seed`), and black
   bars that crop the screen to the aspect ratio `letterbox`: above and below
   for a wider one, at the sides for a narrower one (none when it is 0).
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec2 size;        // the target's size, pixels
    float grain;      // grain strength, 0 = none
    float grainSize;  // grain size, pixels
    float letterbox;  // the aspect ratio to crop to (width / height), 0 = none
    float seed;       // changes every frame
};
#group 3
uniform sampler2D src;

in vec2 uv;
out vec4 outColor;

// An integer hash (PCG): a sine or fract hash of the grid's coordinates loses its precision across a screen and
// weaves a visible pattern into the grain
uint pcg(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

float hash(ivec2 p, uint frame) {
    return float(pcg(uint(p.x) + pcg(uint(p.y) + pcg(frame)))) * (1.0 / 4294967295.0);
}

// Value noise on a grid of `grainSize` pixels: softer than per-pixel noise, new every frame
float grainNoise(vec2 frag) {
    vec2 g = frag / max(grainSize, 1.0);
    ivec2 i = ivec2(floor(g)) + ivec2(4096);
    vec2 f = fract(g);
    f = f * f * (3.0 - 2.0 * f);
    uint frame = uint(seed * 1000.0);
    float a = hash(i, frame), b = hash(i + ivec2(1, 0), frame);
    float c = hash(i + ivec2(0, 1), frame), d = hash(i + ivec2(1, 1), frame);
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void main() {
    vec4 c = texture(src, uv);

    if (grain > 0.0) {
        float lum = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
        // Most in the mid-tones, little in the blacks and the highlights
        float amount = grain * (0.25 + 4.0 * lum * (1.0 - clamp(lum, 0.0, 1.0)));
        c.rgb += (grainNoise(uv * size) - 0.5) * amount;
        c.rgb = max(c.rgb, 0.0);
    }

    if (letterbox > 0.0) {
        float screen = size.x / size.y;
        float visible = screen / letterbox; // share of the height left open
        if (visible < 1.0 && abs(uv.y - 0.5) * 2.0 > visible) c.rgb = vec3(0.0);
        // Narrower than the screen: the share of the width left open
        float visibleX = letterbox / screen;
        if (visibleX < 1.0 && abs(uv.x - 0.5) * 2.0 > visibleX) c.rgb = vec3(0.0);
    }

    outColor = c;
}
