#version 330
#include exposure

/* The local exposure on the meter's grid (filter/exposure_meter): per cell, the
   EV its surfaces and its backdrop are exposed by over the frame's exposure
   (filter/exposure_adapt), read per pixel by the scene's composite.

   A cell's base is its layer's log2 luminance blurred over the cells round it
   (5 x 5, each by its share of that layer: the ground's never mixes with the
   sky's, so no halo crosses the horizon). How far the base sits from the
   metered level past `knee` EV is compressed: by `highlightContrast` above the
   level, `shadowContrast` below it (1 keeps it, 0 flattens it), as a bilateral
   base layer's contrast is scaled down (Chen, Paris & Durand 2007; Unreal
   Engine's local exposure), at most `maxDrop` EV darker and `maxLift` brighter.
   A view whose bases stay within the knee is exposed as by one exposure. The
   backdrop is only darkened: the black of space is no dark scene. With few
   surfaces in view (space) it fades out as the meter's coverage does. It
   follows the scene over `tau` seconds, the same both ways: fast enough to
   leave no trail behind a moving sun, slow enough to hide the meter's
   sampling flicker.

   Out: x the surfaces' EV, y their weight in the cell's neighbourhood (their
   share, centre-weighted as the meter's), z the backdrop's EV, w its weight. */

#group 2
layout(std140) uniform Params {
    float dt;                // seconds since the last frame
    float reset;             // 1: jump to the target (a first frame, a cut)
    float knee;              // EV off the level the base may sit without being compressed
    float highlightContrast; // the share of a brighter base's distance past the knee kept
    float shadowContrast;    // the share of a darker base's distance past the knee kept
    float maxDrop;           // most EV a cell is darkened by
    float maxLift;           // most EV a cell's surfaces are brightened by
    float tau;               // seconds to follow most of the way (1 - 1/e)
    float coverageLo;        // the meter's coverage where it starts..
    float coverageHi;        // ..and where it is full
};
#group 3
uniform sampler2D meter;
uniform sampler2D state;    // filter/exposure_adapt's: texel 1 x the metered level, z the coverage
uniform sampler2D previous; // this pass's output of the frame before

in vec2 uv;
out vec4 outColor;

// The EV a layer's base `b` asks for, off the metered `level`
float localEv(float b, float level) {
    float d = b - level;
    float past = max(abs(d) - knee, 0.0);
    return d > 0.0 ? -min(past * (1.0 - highlightContrast), maxDrop) : min(past * (1.0 - shadowContrast), maxLift);
}

void main() {
    ivec2 cell = ivec2(gl_FragCoord.xy);
    ivec2 size = textureSize(meter, 0);
    // Binomial 5-tap weights: a Gaussian of about one cell
    const float k[5] = float[5](1.0, 4.0, 6.0, 4.0, 1.0);
    vec2 sum = vec2(0.0), share = vec2(0.0);
    float weights = 0.0;
    for (int j = -2; j <= 2; j++) {
        for (int i = -2; i <= 2; i++) {
            ivec2 at = cell + ivec2(i, j);
            if (any(lessThan(at, ivec2(0))) || any(greaterThanEqual(at, size))) continue;
            vec4 m = texelFetch(meter, at, 0);
            float w = k[i + 2] * k[j + 2];
            sum += w * vec2(m.y * m.x, m.w * m.z);
            share += w * vec2(m.y, m.w);
            weights += w;
        }
    }
    vec4 diag = texelFetch(state, ivec2(1, 0), 0);
    float level = diag.x;
    float fade = smoothstep(coverageLo, coverageHi, diag.z);
    float surf = share.x > 0.0 ? fade * localEv(sum.x / share.x, level) : 0.0;
    float sky = share.y > 0.0 ? fade * min(localEv(sum.y / share.y, level), 0.0) : 0.0;
    if (!(level == level)) { surf = 0.0; sky = 0.0; }

    vec4 prev = texelFetch(previous, cell, 0);
    vec2 ev = vec2(surf, sky);
    if (reset < 0.5 && prev == prev) ev = mix(prev.xz, ev, 1.0 - exp(-dt / max(tau, 1e-3)));
    outColor = vec4(ev.x, share.x / max(weights, 1e-6), ev.y, share.y / max(weights, 1e-6));
}
