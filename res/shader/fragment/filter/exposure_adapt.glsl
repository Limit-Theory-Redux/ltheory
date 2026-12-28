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

   The meter: the weighted mean of the histogram's log2 luminance, the
   backdrop's weighed by `skyWeight` against a surface's, with the darkest
   `lowCut` and the brightest `highCut` left out, asking for the EV that brings
   it to `key`. The highlights of everything in view cap it: the brightest
   `highlightShare` may sit `headroom` EV over the key, no more (a day side next
   to a night side, a twilight sky over dark ground: the bright part is exposed
   for, the dark one stays dark). A brightening takes them to the key at most:
   it makes a dark view readable, its brightest part no bright one. Only surfaces in view move the exposure off
   the tonemap's own: with few in view (the backdrop alone, or with ships and
   their explosions over it: space) it stays the tonemap's own, the black of
   space is no dark scene and a fireball in it no bright one. Without a planet's
   ground in view it is brightened by `liftMax` at most: a dark rock filling the view
   would take the sky and all else in space up with it. Of the brightening
   a dark view asks for the eye manages all while the surfaces in view are as
   bright as cones see fully by (`photopicLog2`, cd/m^2 by `luminanceLog2`: a
   dusk, an overcast day, a shadowed valley), down to `darkAdaptation` of it
   once they are as dim as `dimLog2` (a night stays darker than a day); the
   night look comes in only as dim. Real nights are dimmer than the meter's
   range reaches, so below `dimLog2` both stay as they were set. With the
   local exposure on (filter/exposure_local) the highlights are darkened by it
   as far as it takes them (`localKnee`, `localHighlightContrast`,
   `localMaxDrop`; `localMaxDrop` 0 with it off), so they cap the exposure that
   much later, and that much of the brightening is not held back by the eye: a
   twilight sky over dark ground is exposed for the ground and the sky held
   down locally. The
   exposure goes only `strength` of the way asked for, so the picture stays calm
   as bright and dark things pass through the view. The
   level adapts faster toward a brighter scene (`tauBright`) than toward a darker
   one (`tauDark`), as an eye does.

   A meter takes snow for grey ground under more light: a view of white ground
   (snow, ice, salt: filter/exposure_white) is exposed `whiteLift` EV brighter,
   as a photographer does for snow, for the eye anchors to white, not to a
   mid-grey (Krawczyk et al. 2005), but only until the highlights are
   `whiteHeadroom` over the key: past that a white slope in full sun loses its
   shapes in the tonemap's shoulder. Black ground (a lava world's crust) it takes
   for grey ground in a dim light the same way: of a brightening such a view is
   given `blackDrop` EV less, so the ground stays black and the lava in it keeps
   its colour; none is darkened for it. */

#group 2
layout(std140) uniform Params {
    float bands;          // rows of the histogram
    float dt;             // seconds since the last frame
    float reset;          // 1: jump to the target (a first frame, a cut)
    float key;            // the log2 luminance exposed at 0 EV
    float skyWeight;      // the weight of the backdrop's luminance in the mean against a surface's
    float lowCut;
    float highCut;
    float highlightShare;
    float headroom;
    float darkAdaptation; // the share of the brightening a dark view asks for that the eye manages
    float coverageLo;     // the share of the view on surfaces where the meter starts to count..
    float coverageHi;     // ..and where it counts fully
    float evMin;
    float evMax;
    float compensation;   // EV added after the clamps (the scene's bias)
    float tauBright;
    float tauDark;
    float nightLo;        // the adapted level (EV) where the night look starts..
    float nightHi;        // ..and where it is full
    float localKnee;              // the local exposure's (filter/exposure_local): EV off the level kept as is..
    float localHighlightContrast; // ..the share of a brighter base's distance past it kept..
    float localMaxDrop;           // ..and the most EV it darkens by (0: off)
    float luminanceLog2;  // log2 of the cd/m^2 a scene luminance of 1 is (the Sun's light 1.5 on a white surface)
    float photopicLog2;   // log2 cd/m^2 from which the eye adapts fully and sees no night look..
    float dimLog2;        // ..and up to which it manages `darkAdaptation` and sees the night look in full
    float whiteLift;      // EV a view of white ground alone is exposed over what the meter asks for..
    float whiteHeadroom;  // ..and how far over the key (EV) it may take the highlights
    float blackDrop;      // EV a view of black ground alone is brightened less than what the meter asks for
    float liftMax;        // the most EV this view is brightened by (space: little)
    float strength;       // the share of the EV asked for that the exposure goes (0: it stays the tonemap's own)
};
#group 3
uniform sampler2D histogram;
uniform sampler2D previous;

in vec2 uv;
out vec4 outColor;

void main() {
    float h[kExposureBins];   // the mean's weights: the surfaces', the backdrop's by skyWeight
    float m[kExposureBins];   // the bin's mean log2 luminance by those weights
    float a[kExposureBins];   // everything in view, at full weight: the highlights'
    float total = 0.0, everything = 0.0, cells = 0.0, surf = 0.0, surfWeight = 0.0, surfLog = 0.0, white = 0.0;
    int nb = int(bands);
    for (int b = 0; b < kExposureBins; b++) {
        vec4 s = vec4(0.0);
        for (int r = 0; r < nb; r++) s += texelFetch(histogram, ivec2(b, r), 0);
        h[b] = s.y + skyWeight * (s.x - s.y);
        float hl = s.w + skyWeight * (s.z - s.w);
        m[b] = h[b] > 0.0 ? hl / h[b] : exposureBinCenter(float(b));
        a[b] = s.x;
        surfWeight += s.y;
        surfLog += s.w;
        total += h[b];
        everything += s.x;
    }
    for (int r = 0; r < nb; r++) {
        vec3 t = texelFetch(histogram, ivec2(kExposureBins, r), 0).xyz;
        cells += t.x;
        surf += t.y;
        white += t.z;
    }
    float coverage = cells > 0.0 ? surf / cells : 0.0;

    // The trimmed mean (each bin at its own mean, so a view of one luminance
    // meters exactly), and the highlights' level (where the brightest
    // `highlightShare` start, each bin's weight spread evenly over its span)
    float binWidth = (kExposureLogMax - kExposureLogMin) / float(kExposureBins);
    float lo = lowCut * total, hi = (1.0 - highCut) * total, at = (1.0 - highlightShare) * everything;
    float cum = 0.0, cumEvery = 0.0, sum = 0.0, weight = 0.0, light = kExposureLogMin;
    for (int b = 0; b < kExposureBins; b++) {
        float next = cum + h[b];
        float w = max(0.0, min(next, hi) - max(cum, lo));
        sum += w * m[b];
        weight += w;
        cum = next;
        float nextEvery = cumEvery + a[b];
        if (a[b] > 0.0 && cumEvery <= at && nextEvery > at)
            light = kExposureLogMin + (float(b) + (at - cumEvery) / a[b]) * binWidth;
        cumEvery = nextEvery;
    }
    float level = weight > 0.0 ? sum / weight : key;
    // How bright the surfaces in view are to the eye (the backdrop left out: a night sky's glow lights no ground),
    // and how far toward day vision that is
    float surfLevel = surfWeight > 0.0 ? surfLog / surfWeight : kExposureLogMin;
    float photopic = smoothstep(dimLog2, photopicLog2, surfLevel + luminanceLog2);
    float eye = mix(darkAdaptation, 1.0, photopic);

    // How far the local exposure darkens the highlights: their light that much less
    float relief = min(max(light - level - localKnee, 0.0) * (1.0 - localHighlightContrast), localMaxDrop);
    float target = min(key - level, key + headroom + relief - light);
    // Of a brightening the eye manages `eye`, but all that the local exposure pays for by holding the highlights
    // down: the sky it darkens stays about as bright as without it
    if (target > 0.0) target = min(target * eye, max(key - light, 0.0) * eye + relief);
    // White ground is exposed over the mid-grey the meter takes it for, by its share of the surfaces in view, as far
    // as it keeps its shapes
    float whitest = whiteLift * eye * clamp(white / max(surf, 1e-6), 0.0, 1.0);
    target = min(target + whitest, max(target, key + whiteHeadroom - light));
    float black = clamp(-white / max(surf, 1e-6), 0.0, 1.0);
    target = min(target, max(target - blackDrop * black, 0.0));
    target = everything > 0.0 ? smoothstep(coverageLo, coverageHi, coverage) * target : 0.0;
    // The share it goes is of what is left under the limit: a dark view asks for far more than that
    target = strength * min(target, liftMax);
    target = clamp(target, evMin - 1.0, max(evMax, nightHi) + 1.0);

    float adapted = texelFetch(previous, ivec2(0, 0), 0).x;
    if (reset > 0.5 || !(adapted == adapted)) {
        adapted = target;
    } else {
        float tau = target < adapted ? tauBright : tauDark;
        adapted += (target - adapted) * (1.0 - exp(-dt / max(tau, 1e-3)));
    }
    float exposure = clamp(adapted, evMin, evMax) + compensation;
    float night = smoothstep(nightLo, nightHi, adapted) * (1.0 - photopic);

    if (gl_FragCoord.x < 1.0) outColor = vec4(adapted, exposure, night, target);
    else outColor = vec4(level, light, coverage, everything);
}
