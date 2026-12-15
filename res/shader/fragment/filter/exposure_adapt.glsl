#version 330
#include exposure

/* The exposure for this frame from the histogram (filter/exposure_histogram)
   and the state of the frame before (see include/exposure). Two texels:
     0: x the adapted level (EV; the eye's adaptation, past the exposure's
        clamps by a margin), y the exposure (EV, clamped, with the scene's
        compensation), z the night look's strength, w the EV the meter asked for;
     1: diagnostics: x the metered log2 luminance, y the highlights' (the
        `highlightShare` brightest), z the share of the view on surfaces, w the
        histogram's total weight.

   The meter: the weighted mean of the histogram's log2 luminance with the
   darkest `lowCut` and the brightest `highCut` left out, asking for the EV that
   brings it to `key`. Only surfaces in view make the view darker than the
   tonemap's own exposure: with few in view (the backdrop alone: space) the
   exposure stays the tonemap's own, the black of space is no dark scene. The
   highlights cap it: the brightest `highlightShare` may sit `headroom` EV over
   the key, no more (a day side next to a night side: the day side is exposed
   for, the night side stays black). The level adapts faster toward a brighter
   scene (`tauBright`) than toward a darker one (`tauDark`), as an eye does. */

#group 2
layout(std140) uniform Params {
    float bands;          // rows of the histogram
    float dt;             // seconds since the last frame
    float reset;          // 1: jump to the target (a first frame, a cut)
    float key;            // the log2 luminance exposed at 0 EV
    float lowCut;
    float highCut;
    float highlightShare;
    float headroom;
    float coverageLo;     // the share of the view on surfaces where the meter starts to count..
    float coverageHi;     // ..and where it counts fully
    float evMin;
    float evMax;
    float compensation;   // EV added after the clamps (the scene's bias)
    float tauBright;
    float tauDark;
    float nightLo;        // the adapted level (EV) where the night look starts..
    float nightHi;        // ..and where it is full
};
#group 3
uniform sampler2D histogram;
uniform sampler2D previous;

in vec2 uv;
out vec4 outColor;

void main() {
    float h[kExposureBins];
    float total = 0.0, cells = 0.0, surf = 0.0;
    int nb = int(bands);
    for (int b = 0; b < kExposureBins; b++) {
        float s = 0.0;
        for (int r = 0; r < nb; r++) s += texelFetch(histogram, ivec2(b, r), 0).x;
        h[b] = s;
        total += s;
    }
    for (int r = 0; r < nb; r++) {
        vec4 t = texelFetch(histogram, ivec2(kExposureBins, r), 0);
        cells += t.x;
        surf += t.y;
    }
    float coverage = cells > 0.0 ? surf / cells : 0.0;

    // The trimmed mean, and the highlights' level (where the brightest
    // `highlightShare` start), each bin's weight spread evenly over its span
    float binWidth = (kExposureLogMax - kExposureLogMin) / float(kExposureBins);
    float lo = lowCut * total, hi = (1.0 - highCut) * total, at = (1.0 - highlightShare) * total;
    float cum = 0.0, sum = 0.0, weight = 0.0, light = kExposureLogMin;
    for (int b = 0; b < kExposureBins; b++) {
        float next = cum + h[b];
        float w = max(0.0, min(next, hi) - max(cum, lo));
        sum += w * exposureBinCenter(float(b));
        weight += w;
        if (h[b] > 0.0 && cum <= at && next > at)
            light = kExposureLogMin + (float(b) + (at - cum) / h[b]) * binWidth;
        cum = next;
    }
    float level = weight > 0.0 ? sum / weight : key;

    float meter = smoothstep(coverageLo, coverageHi, coverage) * (key - level);
    float cap = key + headroom - light;
    float target = total > 0.0 ? min(meter, cap) : 0.0;
    target = clamp(target, evMin - 1.0, max(evMax, nightHi) + 1.0);

    float adapted = texelFetch(previous, ivec2(0, 0), 0).x;
    if (reset > 0.5 || !(adapted == adapted)) {
        adapted = target;
    } else {
        float tau = target < adapted ? tauBright : tauDark;
        adapted += (target - adapted) * (1.0 - exp(-dt / max(tau, 1e-3)));
    }
    float exposure = clamp(adapted, evMin, evMax) + compensation;
    float night = smoothstep(nightLo, nightHi, adapted);

    if (gl_FragCoord.x < 1.0) outColor = vec4(adapted, exposure, night, target);
    else outColor = vec4(level, light, coverage, total);
}
