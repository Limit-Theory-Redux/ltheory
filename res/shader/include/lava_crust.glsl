#ifndef include_lava_crust
#define include_lava_crust

#include lava_field

/* -- The crust on open lava -------------------------------------------------------
   A lava lake's or sea's skin as a pixel sees it from nearer than orbit
   (include/lava_afar has it from there). Its plates part along seams at every scale
   the pixel shows, down to plates a few metres wide, each scale's drifting with the
   crust and torn ragged by the finer ones' noise; those too fine to show stand by
   their light. A seam opens and closes along its length, as on a lava lake: most of
   its net is only a line in a black, wrinkled skin, and where it stands open it
   glows. The crust breaks up where it grinds on the shore and where it has sunk:
   there its plates lie apart on open lava, ever closer away from it. Requires: math.
---------------------------------------------------------------------------------- */

struct LavaCrust {
  LavaLight light;  // of the lava between and through its plates
  float broken;     // how far it is broken up, 0..1
  float plates;     // how high its plates stand (radians)
  float tone;       // its skin's wrinkles, darker and paler, about -0.6..0.6
  vec3 slope;       // the plates' sides and the wrinkles, over the surface
};

// The crust at `p`, `depth` (radians) in from its shore, at the time `t`, seen by a pixel `foot` wide along `look`, a
// direction that stands at `slant` (a cosine) to the surface.
LavaCrust lavaCrust(PlanetPoint p, vec3 so, float t, float foot, float facing, vec3 look, float depth) {
  LavaCrust o;
  o.light = LavaLight(1.0, 1.0);
  o.broken = 1.0;
  o.plates = 0.0;
  o.tone = 0.0;
  o.slope = vec3(0.0);
  vec3 n = normalize(p.hi + p.lo);
  // The broken rim stands from afar for the many small ones along a shore, and narrows with the pixel down to its own
  // width: with the pixel's narrow side, or a far shore seen at a grazing angle would glow as one band.
  float rimmed = clamp(foot * sqrt(max(facing, 0.01)) / 1.1e-5, 0.004, 1.0);
  vec3 stray = 0.0045 * detailFade(foot, 60.0) * lavaNoiseD(n * 38.0 + so, 5160u).yzw;
  vec3 w = n + stray;
  float busy = smoothstep(-0.25, 0.55, gradNoise(w * 9.0 + so, 5170u) + 0.5 * gradNoise(w * 27.0 + so, 5171u));
  float drift = t * kLavaDrift;
  vec4 noises[kLavaCrustScales];
  vec3 borders[kLavaCrustScales];
  vec3 acrosses[kLavaCrustScales];  // the way over each border
  float pixels[kLavaCrustScales];   // the pixel's width across each border
  float slant = max(abs(dot(look, n)), 0.01);
  // The way it is stretched.
  vec3 along = normalize(look - dot(look, n) * n + 1e-6 * vec3(n.y, n.z, n.x));
  float shown[kLavaCrustScales];
  int scales = 0;
  float freq = 42.0;
  for (int i = 0; i < kLavaCrustScales; ++i) {
    float seen = 1.0 - smoothstep(0.03, 0.12, foot * freq);
    if (seen <= 0.0) break;
    vec3 cell, place;
    planetLattice(PlanetPoint(p.hi, p.lo + 0.3 * stray), 0.75 * freq, so + vec3(drift * freq, 0.0, 0.0), cell, place);
    vec4 x = gradNoiseDAt(cell, place, 5200u + uint(i));
    noises[i] = x;
    shown[i] = seen;
    scales = i + 1;
    // The skin wrinkles at every scale: its relief, and its shade.
    o.tone += seen * 0.3 * x.x;
    o.slope += seen * 0.16 * x.yzw;
    freq *= 4.0;
  }
  o.slope -= n * dot(o.slope, n);
  vec3 bend = 0.3 * stray;
  for (int i = scales - 1; i >= 0; --i) {
    freq *= 0.25;
    bend += shown[i] * 0.17 / freq * noises[i].yzw;
    vec3 cell, place;
    planetLattice(PlanetPoint(p.hi, p.lo + bend), freq, so + vec3(drift * freq, 0.0, 0.0), cell, place);
    vec3 across;
    borders[i] = lavaPlateBorder(cell, place, n, 5180u + uint(i), across);
    acrosses[i] = across;
    float lies = dot(across, along);
    pixels[i] = foot * freq * sqrt(mix(slant, 1.0 / slant, lies * lies));
  }

  // How far from the shore the crust is whole (0 at it, 1 whole), and its plates there.
  float sunk = smoothstep(0.42, 0.7, gradNoise(w * 16.0 + so, 5165u) + 0.35 * gradNoise(w * 52.0 + so, 5166u)
                                     + 0.6 * o.tone);
  float rim = 0.0016 * rimmed * mix(0.5, 1.5, smoothstep(-0.3, 0.3, gradNoise(n * 26.0 + so, 5167u)));
  float away = min(saturate(depth / rim), 1.0 - 0.6 * sunk);
  // (Where it has sunk its plates are broader ones, and the lava between them has skinned over here and there.)
  float broad = rim * mix(1.0, 4.0, sunk), skinned = 0.16 * sunk * smoothstep(0.25, -0.25, o.tone);
  float dark = 0.0, known = 0.0;

  // Unresolved, a skin stands at its mean.
  LavaLight seams = LavaLight(0.0, 1.0);
  float strength = 0.7 + 1.0 * busy, coarser = 2.0 * busy - 1.0;
  freq = 42.0;
  for (int i = 0; i < scales; ++i) {
    float skin = 0.6 * (i + 2 < scales ? mix(0.45, lavaSkin(borders[i + 2]), shown[i + 2]) : 0.45)
               + 0.4 * (i + 3 < scales ? mix(0.45, lavaSkin(borders[i + 3]), shown[i + 3]) : 0.45);
    // Its seams stand open in some stretches and are shut in others, by the next finer scale's noise.
    float gape = i + 1 < scales ? mix(0.0, noises[i + 1].x, shown[i + 1]) : 0.0;
    float opens = smoothstep(-0.3, 0.35, gape + 0.5 * noises[i].x + 0.4 * busy);
    LavaLight seam = lavaSeam(borders[i].x, foot * freq, pixels[i], opens * smoothstep(-0.5, 0.9, coarser),
                              strength * mix(0.04, 1.0, opens), skin);
    seam.share *= shown[i];
    seams = lavaBrighter(seams, seam);
    float stands = shown[i] * min(0.02 / freq, kLavaPlateHigh);
    o.plates += stands * smoothstep(0.0, 0.12, borders[i].x);
    // It falls toward the plate it meets.
    float side = saturate(borders[i].x / 0.12);
    o.slope -= stands * freq * 6.0 * side * (1.0 - side) / 0.12 * acrosses[i];
    // The rim's plates: those about a fifth as wide as it, some still missing near the shore, as angular as they broke.
    float fits = shown[i] * exp2(-0.9 * abs(log2(0.2 * broad * freq)));
    float there = 1.0 - smoothstep(0.03 + 1.05 * away, 0.27 + 1.05 * away, borders[i].y);
    float whole = smoothstep(0.0, mix(0.07, 0.03, away), borders[i].x) * smoothstep(0.0, 0.03, borders[i].z);
    dark = 1.0 - (1.0 - dark) * (1.0 - fits * there * mix(0.8, 1.0, smoothstep(0.0, 0.3, borders[i].z)) * whole);
    known += fits;
    coarser = 1.6 * noises[i].x;
    strength *= 0.75;
    freq *= 4.0;
  }
  float unseen = scales > 0 ? 1.0 - shown[scales - 1] : 1.0;
  seams = lavaBrighter(seams, LavaLight(unseen * strength * (0.004 + 0.03 * busy * busy), 0.92));
  dark = mix(away, dark, smoothstep(0.03, 0.2, known));
  o.broken = 1.0 - smoothstep(0.55, 1.0, away);
  // (Wide open lava skins over at once; only a narrow seam shows it as hot as it wells up.)
  o.light = lavaBrighter(seams, LavaLight(1.0, mix(0.6, 0.9 - skinned - 0.1 * away - 0.36 * dark, o.broken)));
  return o;
}

#endif
