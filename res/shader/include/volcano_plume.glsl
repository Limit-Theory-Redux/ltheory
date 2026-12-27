#ifndef include_volcano_plume
#define include_volcano_plume

#include blackbody

/* -- Volcanoes' smoke near the eye ------------------------------------------------
   The column over a vent as a volume to march: it widens by some 0.15 of its height as it takes in air (Morton,
   Taylor and Turner 1956), bends with the wind, and where it weighs no more than the air round it spreads into a
   slab that drifts downwind (an umbrella). A few kilometres high over a small vent, some twenty over a great one
   (Mastin et al. 2009). Ash-dark, its billows shading each other, its foot lit by its own fire.
   All in the vent's own frame, in metres: x downwind, y across, z up.
   Requires, before it: `vec2 plumeNoise(vec3 q, float lod)`, billows (about 0..1, 0.55 the mean) and finer ones.
---------------------------------------------------------------------------------- */

const int kPlumeSteps = 56;

struct Plume {
  float highM;   // how high it rises; 0 none
  float wideM;   // its radius at the vent
  float dense;   // how thick its smoke is (1 a great eruption's, less for steam)
  float salt;    // sets it apart from others
  float time;    // seconds
};

struct PlumeView {
  vec3 light;    // what it sends toward the eye
  float trans;   // what it lets through
  float distM;   // how far it lies, on the whole
};

// How far inside the plume's outline `p` lies (about 1 at its middle, 0 at its edge), `outM` how far off it is outside.
float plumeShape(Plume f, vec3 p, out float outM) {
  float h = f.highM, z = p.z / h, up = max(z, 0.0);
  float lean = 0.42 * h * up * up;
  // It swells where it slows, at its top.
  float wide = f.wideM + 0.15 * max(p.z, 0.0) + 0.13 * h * smoothstep(0.45, 0.95, z);
  float column = 1.0 - length(vec2(p.x - lean, p.y)) / wide;
  column = min(column, 3.0 * (0.98 - z));
  column = min(column, (p.z + f.wideM) / f.wideM);
  // The umbrella: round over the column, drawn out downwind, sinking and thinning as it goes.
  float s = p.x - 0.4 * h, down = max(s, 0.0) / h;
  float thick = h * (0.17 + 0.03 * down);
  vec3 q = vec3(min(s, 0.0) / (0.46 * h), p.y / (h * (0.44 + 0.3 * down)), (z - 0.84 + 0.03 * down) * h / thick);
  float slab = 1.0 - length(q) - 0.95 * smoothstep(0.0, 5.0, down);
  outM = max(min(-column * wide, -slab * thick), 0.0);
  // The one flows into the other.
  float both = clamp(0.5 + 0.5 * (column - slab) / 0.5, 0.0, 1.0);
  return mix(slab, column, both) + 0.5 * both * (1.0 - both);
}

// Its smoke's density (0..1) at `p`.
float plumeSmoke(Plume f, vec3 p, float lod, out float outM) {
  float shape = plumeShape(f, p, outM);
  if (shape < -0.8) return 0.0;
  // Its billows ride up the column and on with the wind; the great ones are as wide as the column, each holds finer.
  float h = f.highM, up = smoothstep(0.6, 0.9, p.z / h);
  vec3 q = p - vec3(mix(0.0, 0.0012, up), 0.0, mix(0.004, 0.0, up)) * h * mod(f.time, 1e4);
  q = q / (1.3 * h) + f.salt * vec3(0.37, 0.71, 0.13);
  vec2 great = plumeNoise(q, lod), small = plumeNoise(q * 2.7 + 0.31, lod + 1.4);
  float fine = plumeNoise(q * 8.3 + 0.17, lod + 3.0).y;
  float billows = 2.2 * (great.x - 0.55) + 1.2 * (small.x - 0.55) + 0.45 * (fine - 0.5);
  return saturate(4.0 * (1.2 * shape + 0.8 * billows - 0.1));
}

// The plume along the ray `ro` + t `rd` (its own frame, metres) as far as `tMax`, lit by `beam` from `toStar` and the
// sky's `skyLit`; `fire` its vent's light, `jitter` (0..1) moves the first step, `pixelAngle` a pixel's width
// a metre off.
PlumeView plumeAlong(Plume f, vec3 ro, vec3 rd, float tMax, vec3 toStar, vec3 beam, vec3 skyLit, vec3 fire,
                     float pixelAngle, float jitter) {
  PlumeView v = PlumeView(vec3(0.0), 1.0, 0.0);
  float h = f.highM;
  vec3 low = vec3(-0.7, -2.1, -0.02) * h, high = vec3(5.4, 2.1, 1.2) * h;
  vec3 inv = 1.0 / mix(rd, vec3(1e-6), vec3(lessThan(abs(rd), vec3(1e-6))));
  vec3 a = (low - ro) * inv, b = (high - ro) * inv;
  vec3 near = min(a, b), far = max(a, b);
  float t = max(max(max(near.x, near.y), near.z), 0.0), end = min(min(min(far.x, far.y), far.z), tMax);
  if (end <= t) return v;
  float extinct = 38.0 * f.dense / h;
  float u = dot(rd, toStar);
  float forward = 0.8 + 0.7 * pow(saturate(u), 6.0);
  float seen = 0.0, least = 0.028 * h;
  t += jitter * least;
  for (int i = 0; i < kPlumeSteps; ++i) {
    if (t >= end || v.trans < 0.02) break;
    vec3 p = ro + rd * t;
    float outM, unused;
    float lod = max(log2(max(t * pixelAngle, 0.3 * least) * 128.0 / (1.3 * h)), 0.0);
    float d = plumeSmoke(f, p, lod, outM);
    float stride = max(least, 0.6 * outM);
    if (d > 0.002) {
      // The smoke between here and the star, from two samples toward it.
      float depth = 0.05 * h * plumeSmoke(f, p + toStar * (0.03 * h), lod + 0.5, unused)
                  + 0.16 * h * plumeSmoke(f, p + toStar * (0.13 * h), lod + 1.0, unused);
      depth *= extinct;
      float lit = 0.62 * forward * exp(-depth) + 0.25 * exp(-0.3 * depth);
      float z = p.z / h;
      vec3 source = beam * lit + skyLit * (0.35 + 0.65 * saturate(z));
      // Ash darkens it, most where it is new; it pales as it drifts off and its ash falls out.
      source *= mix(vec3(0.2, 0.17, 0.155), vec3(0.42, 0.39, 0.37), smoothstep(0.3, 4.0, p.x / h + 0.5 * z));
      // Its vent's fire on it from beneath, and the glowing jet at its foot.
      float axis = length(p.xy) / (f.wideM + 0.15 * max(p.z, 0.0));
      source += fire * (0.35 * exp(-z / 0.09) * (0.5 + 0.5 * d) + 0.03 * exp(-z / 0.4)
                        + 6.0 * exp(-z / 0.02 - 3.0 * axis * axis));
      float pass = exp(-extinct * d * least);
      v.light += v.trans * (1.0 - pass) * source;
      seen += v.trans * (1.0 - pass) * t;
      v.trans *= pass;
      stride = least;
    }
    t += stride;
  }
  float weight = 1.0 - v.trans;
  v.trans = max(v.trans - 0.02, 0.0) / 0.98;
  v.distM = weight > 1e-4 ? seen / weight : 0.0;
  return v;
}

#endif
