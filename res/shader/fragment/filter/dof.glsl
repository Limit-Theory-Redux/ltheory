#version 330

/* -- Depth of field --------------------------------------------------------------
   A thin-lens blur by depth, gathered in one pass. Each texel's circle of
   confusion (CoC) is the lens's: `aperture` times how far its distance is from
   the focus distance, relative to that distance, in pixels, capped at
   `maxRadius`. The texel then averages the taps of a golden-angle spiral out to
   its own CoC. A tap counts as far as its own CoC reaches the texel, so a
   sharp subject keeps its edge against a blurred background; a tap behind the
   texel can't blur further than the texel itself, so the background doesn't
   bleed over a subject in focus. Nothing drawn (depth 0) is at infinity.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec2 size;          // the target's size, pixels
    float focus;        // the focus distance, world units
    float aperture;     // CoC in pixels of a texel at infinity (or at half the focus distance)
    float maxRadius;    // the largest CoC, pixels
    float nearScale;    // how much stronger the blur in front of the focus is than behind it
};
#group 3
uniform sampler2D src;
uniform sampler2D texDepth;

in vec2 uv;
out vec4 outColor;

const int TAPS = 48;
const float GOLDEN_ANGLE = 2.39996323;
const float FAR = 1e30;

float coc(float d) {
    if (d <= 0.0) d = FAR;
    float f = max(focus, 1e-3);
    // 1 - f / d: 0 at the focus, 1 at infinity, below -1 nearer than half of it
    float k = 1.0 - f / d;
    if (k < 0.0) k *= nearScale;
    return min(abs(k) * aperture, maxRadius);
}

void main() {
    vec2 px = 1.0 / size;
    float d0 = texture(texDepth, uv).x;
    float r0 = coc(d0);
    float depth0 = d0 <= 0.0 ? FAR : d0;
    vec4 c0 = texture(src, uv);
    if (r0 < 0.5 && maxRadius < 0.5) {
        outColor = c0;
        return;
    }

    // The spiral reaches the largest CoC near this texel: the gather radius is
    // the cap, and each tap is weighed by whether its own CoC covers the texel.
    float reach = maxRadius;
    vec3 sum = c0.rgb;
    float wsum = 1.0;
    for (int i = 1; i < TAPS; i++) {
        float t = float(i) / float(TAPS);
        float r = sqrt(t) * reach;
        float a = float(i) * GOLDEN_ANGLE;
        vec2 q = uv + vec2(cos(a), sin(a)) * r * px;
        float d = texture(texDepth, q).x;
        float depth = d <= 0.0 ? FAR : d;
        float rq = coc(d);
        // Behind the texel: blurs no further than the texel's own CoC
        if (depth > depth0) rq = min(rq, r0);
        float w = clamp(rq - r + 1.0, 0.0, 1.0);
        sum += texture(src, q).rgb * w;
        wsum += w;
    }
    outColor = vec4(sum / wsum, c0.a);
}
