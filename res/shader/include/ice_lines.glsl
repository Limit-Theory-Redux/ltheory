#ifndef include_ice_lines
#define include_ice_lines

/* -- The lines across an icy crust -------------------------------------------------------
   After Europa's lineae: a shell of ice pulled about by tides cracks along great arcs, and each crack grows into a
   ridge or a pair of them with reddish, darker ground along its flanks. They run nearly straight for up to a thousand
   kilometres and more, tapering out at their ends, and cross one another every way; the narrower, the more of them.
   A wide one is no even track: it swells and thins, its flanks fray, and its pale middle wanders from one side to the
   other and closes in places, where a pair of ridges is one, or a trough not yet a ridge.
   Found by the pixel: each line is as wide as it is however far the eye, and a line narrower than a pixel dims to the
   share of it it takes, so none blurs, breaks into dashes or shimmers.
----------------------------------------------------------------------------------- */

#include planet_detail

struct IceLines {
  float dark;  // how much of the reddish ground along them it is, 0..1
  float pale;  // how much of the clean ice of a wide one's middle
  vec3 rise;   // their ridges' slope over the unit sphere (rise over run)
};

const int kIceLineSizes = 5;
const int kIceLineWays = 3;               // the ways the lines of a size run
const float kIceLineFreq = 4.5;           // the widest ones' number a radian across them
const float kIceLineStep = 2.9;           // each next size's, times the last's
const float kIceLineWide = 0.03;          // half a line's width against the room it has

// The lines at the unit direction `n`, seen as fine as `foot` (radians).
IceLines iceLines(vec3 n, float foot, uint salt) {
  IceLines lines = IceLines(0.0, 0.0, vec3(0.0));
  float freq = kIceLineFreq, clear = 1.0;
  for (int k = 0; k < kIceLineSizes; ++k) {
    if (kIceLineWide < 0.04 * foot * freq) break;
    vec3 q = n * freq * 0.3;
    vec2 bend = 0.5 * vec2(gradNoise(q, salt + uint(k)), gradNoise(q + 17.3, salt + uint(k)));
    for (int j = 0; j < kIceLineWays; ++j) {
      uint own = salt + uint(16 * k + j) + 40u;
      // They run round this way's axis, `side` of it.
      vec3 axis = normalize(cellHash(vec3(3.0, 7.0, float(j)), own) - 0.5 + vec3(1e-3, 0.0, 0.0));
      vec3 side = normalize(cross(axis, abs(axis.y) < 0.8 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
      float c = dot(n, axis), u = c * freq + (j == 1 ? bend.y : bend.x);
      float i = floor(u);
      vec3 h = cellHash(vec3(i, 11.0, 5.0), own);
      // Each runs over a stretch of its way, tapering out.
      float along = dot(n, side) * freq * 0.35 + 61.0 * h.y;
      float lies = gradNoise(vec3(along, 0.5, 0.5 + i), own + 1u) + 0.5 * (h.z - 0.5);
      float wide = kIceLineWide / freq * mix(0.4, 1.4, h.z * h.z) * smoothstep(0.02, 0.2, lies);
      if (wide <= 0.0) continue;
      float run = sqrt(max(1.0 - c * c, 0.01));
      float d = (u - i - 0.5 - 0.4 * (h.x - 0.5)) / (freq * run);
      if (abs(d) > 4.0 * (wide + foot)) continue;
      // How it changes along its way: `swell` over some ten widths, `part` where it has a middle.
      float swell = gradNoise(vec3(along * 7.0, 2.5, 0.5 + i), own + 2u);
      float part = smoothstep(-0.12, 0.22, gradNoise(vec3(along * 4.0, 4.5, 0.5 + i), own + 3u));
      float side2 = 0.8 * gradNoise(vec3(along * 5.0, 6.5, 0.5 + i), own + 4u);
      float fray = detailFade(foot, 1.5 / wide) * gradNoise(n * 1.5 / wide, own + 5u);
      wide *= max(1.0 + 0.9 * swell + 0.6 * fray, 0.35);
      // A soft-edged band as a pixel sees it: as much wider as the pixel is, and as much fainter.
      float seen = sqrt(wide * wide + 0.3 * foot * foot);
      float dark = wide / seen * exp(-d * d / (seen * seen));
      lines.dark = 1.0 - (1.0 - lines.dark) * (1.0 - 0.85 * dark);
      float crest = 0.22 * wide, crestSeen = sqrt(crest * crest + 0.3 * foot * foot);
      float mid = d - side2 * wide;
      lines.pale = max(lines.pale, k < 2 ? part * crest / crestSeen * exp(-mid * mid / (crestSeen * crestSeen)) : 0.0);
      // A pair of ridges with a trough between them, one higher than the other, or one ridge where they meet.
      float close = 1.0 - smoothstep(0.1, 0.4, foot / wide);
      if (close > 0.0) {
        float apart = 0.4 * part * wide, low = mix(0.5, 1.0, part);
        float a = (mid - apart) / (0.3 * wide), b = (mid + apart) / (0.3 * wide);
        float slope = -0.35 * low * (a * exp(-a * a) + (1.0 + 1.5 * side2) * b * exp(-b * b));
        lines.rise += close * slope * (axis - n * c) / run;
      }
    }
    freq *= kIceLineStep;
  }
  return lines;
}

#endif
