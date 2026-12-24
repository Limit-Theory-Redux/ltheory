#ifndef include_asteroid_scan
#define include_asteroid_scan

/* -- A rock's veins from outside --------------------------------------------------
   The veins of a rock drawn as a scanner's map shows them: a bright line where a vein
   breaks the surface, and fainter ones where it passes through shells of the rock
   further in, which seen together show which way it leads down.
----------------------------------------------------------------------------------- */

#define SCAN_SHELLS 5
const float kVeinGrid = 0.018;    // what the volume's grid blurs the distance to a vein by, at most

// The veins' lines seen from the ground `p` (object units, the rock's radius 1) along `into` (unit) past the mesh's
// normal `n`: `px` how wide a line is (pixels), `deepest` how far down the shells go, 0 to 1, `salt` the rock's.
// x the lines, y the soft light about them.
vec2 asVeinLines(vec3 p, vec3 n, vec3 into, vec4 xform, float px, float deepest, uint salt) {
  if (xform.w <= 0.0) return vec2(0.0);
  vec2 sum = vec2(0.0);
  float slant = 1.0 / max(-dot(n, into), 0.4);
  for (int i = 0; i < SCAN_SHELLS; ++i) {
    float part = float(i) / float(SCAN_SHELLS - 1);
    vec3 q = p + into * (0.24 * part * slant);
    // The seams' own wander (asOre)
    vec4 w = asNoise(q * 4.3, salt + 201u);
    vec2 v = asVein(q + 0.006 * w.yzw, xform);
    // How many pixels off: across the vein, which runs evenly through its middle
    float off = abs(v.x) / max(length(vec2(dFdx(v.x), dFdy(v.x))), 1e-4);
    // Past a vein's rim the distance across changes its sign with no vein there
    float there = 1.0 - smoothstep(kVeinGrid, 1.7 * kVeinGrid, v.y);
    // Its lenses: swollen here, thin there
    float lens = smoothstep(-0.45, 0.25, w.x);
    float wide = px * mix(0.6, 1.0, lens) * (1.0 - 0.45 * part);
    float shown = there * mix(0.4, 1.0, lens) * (i == 0 ? 1.0 : 0.5 * pow(1.0 - part, 1.2) + 0.07)
                * smoothstep(part - 0.2, part, deepest);
    sum += shown * vec2(1.0 - smoothstep(wide - 0.5, wide + 0.7, off), exp(-off / (5.0 * px)));
  }
  return sum;
}

// How much of a laser's gain from hitting a vein there is in the direction `dir` from the rock's middle, 0 to 1
// (MiningSystem:veinShare): `spots` the directions the deposit is worked from, `count` of them, `full` the cosine
// within which of one the laser takes its whole rate.
float asScanShare(vec3 dir, vec4 spots[24], int count, float full) {
  float best = -1.0;
  for (int i = 0; i < min(count, 24); ++i) best = max(best, dot(dir, spots[i].xyz));
  return smoothstep(2.0 * full - 1.0, full, best);
}

// Lines where `x` passes a whole number, `px` pixels wide; too close together to be told apart they are the even
// tone they would blur into.
float scanLines(float x, float px) {
  float w = max(fwidth(x), 1e-6);
  float line = 1.0 - smoothstep(0.5 * px - 0.5, 0.5 * px + 0.5, abs(fract(x - 0.5) - 0.5) / w);
  return mix(line, min(px * w, 1.0), smoothstep(0.12, 0.3, w));
}

#endif
