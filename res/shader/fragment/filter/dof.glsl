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

   The taps lie in the lens's opening (`shape`), which is what a small light out
   of focus shows: a round iris, one of five or six blades, the tall oval of an
   anamorphic lens (as large as the round one), or the ring of a mirror lens.
   `spread` is the mip the taps read the frame at, so that they leave no gaps.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec2 size;          // the target's size, pixels
    float focus;        // the focus distance, world units
    float aperture;     // CoC in pixels of a texel at infinity (or at half the focus distance)
    float maxRadius;    // the largest CoC, pixels
    float nearScale;    // how much stronger the blur in front of the focus is than behind it
    float spread;       // the frame's mip the taps read
    int rings;          // of taps round the texel, one inside the other
    int shape;          // 0 round, 1 five blades, 2 six, 3 oval, 4 ring
};
#group 3
uniform sampler2D src;
uniform sampler2D texDepth;

in vec2 uv;
out vec4 outColor;

const int MOST_RINGS = 12;
const float PI = 3.14159265;
const float MIRROR = 0.55;   // how much of a mirror lens's opening its small mirror covers, of the radius
const float FAR = 1e30;
const float SKY = 5e5;       // from this depth on it is the backdrop (which may write one), or a star

float coc(float d) {
    if (d <= 0.0) d = FAR;
    float f = max(focus, 1e-3);
    // 1 - f / d: 0 at the focus, 1 at infinity, below -1 nearer than half of it
    float k = 1.0 - f / d;
    if (k < 0.0) k *= nearScale;
    return min(abs(k) * aperture, maxRadius);
}

// A star is a bright pixel or two in the frame, far less light than it sends: spread over the opening nothing of it
// would show. What stands well out of the sky round it gets up to this many times more, for a blur a twentieth of
// the picture's height in radius, and less for less.
const float LIGHTS = 26.0;
const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);

// The frame at `at`, where it is blurred by `radius` pixels; `sky` where only that is.
vec3 seen(vec2 at, float radius, bool sky) {
    float mip = min(spread, log2(max(radius, 1.0)));
    vec3 c = textureLod(src, at, mip).rgb;
    if (mip <= 0.0 || !sky) return c;
    float about = dot(textureLod(src, at, mip + 2.0).rgb, LUMA);
    float light = dot(c, LUMA);
    float above = clamp((light / max(about, 1e-5) - 1.4) * 0.5, 0.0, 1.0);
    // (less for what is bright as it is: a ship's own light before the sky)
    return c * (1.0 + LIGHTS * above * min(20.0 * radius / size.y, 1.0) / (1.0 + 10.0 * light));
}

// Where in the opening the tap at angle `a` and `r` from its middle lies.
vec2 opening(float a, float r) {
    vec2 at = vec2(cos(a), sin(a)) * r;
    if (shape == 1 || shape == 2) {
        // A corner straight up: the edge between two corners comes in to cos(pi / blades) of the radius
        float blade = 2.0 * PI / (shape == 1 ? 5.0 : 6.0);
        float off = mod(a - 0.5 * PI, blade) - 0.5 * blade;
        return at * cos(0.5 * blade) / cos(off);
    }
    if (shape == 3) return at * vec2(0.7071, 1.4142);
    return at;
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

    // The outermost ring is the largest CoC there can be: the gather radius is
    // the cap, and each tap is weighed by whether its own CoC covers the texel.
    // Each ring has as many taps more than the one inside it as the opening has
    // corners, one of them in each corner: its straight edges stay straight.
    float reach = maxRadius;
    // Behind a mirror lens's small mirror there is no light, so a blurred texel's own is not in it
    float own = shape == 4 ? clamp(1.0 - MIRROR * r0, 0.0, 1.0) : 1.0;
    vec3 sum = seen(uv, r0, depth0 > SKY) * own;
    float wsum = own;
    int corners = shape == 1 ? 5 : 6;
    int ring = 1, at = 0;
    for (int i = 0; i < 6 * MOST_RINGS * (MOST_RINGS + 1) / 2; i++) {
        if (at >= corners * ring) {
            ring++;
            at = 0;
        }
        if (ring > rings) break;
        float r = reach * float(ring) / float(rings);
        float a = 0.5 * PI + 2.0 * PI * float(at) / float(corners * ring);
        at++;
        vec2 q = uv + opening(a, r) * px;
        float d = texture(texDepth, q).x;
        float depth = d <= 0.0 ? FAR : d;
        float rq = coc(d);
        // Behind the texel: blurs no further than the texel's own CoC
        if (depth > depth0) rq = min(rq, r0);
        float w = clamp(rq - r + 1.0, 0.0, 1.0);
        if (shape == 4) w *= clamp(r - MIRROR * rq + 1.0, 0.0, 1.0);
        sum += seen(q, rq, depth > SKY) * w;
        wsum += w;
    }
    outColor = vec4(wsum > 1e-3 ? sum / wsum : c0.rgb, c0.a);
}
