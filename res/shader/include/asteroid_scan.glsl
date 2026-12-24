#ifndef include_asteroid_scan
#define include_asteroid_scan

/* -- A rock's veins from outside --------------------------------------------------
   The light of ore inside a rock, as if the rock let it through: a ray bent into the
   ground is followed through the vein volume (`asVein`), each vein it passes adding its
   light, wider and fainter the deeper it lies. Where a vein breaks the surface it is
   sharp, further in it is a soft sheet leading down.
----------------------------------------------------------------------------------- */

#define SCAN_STEPS 12
const float kScanDepth = 0.26;    // how deep it looks (object units, the rock's radius 1)
const float kScanFades = 0.085;   // the depth over which a vein's light falls to a third
const float kVeinHalf = 0.004;    // half a vein's thickness, about (Config.gen.asteroids.veins.thickness)

// How far `p` lies from the middle of the nearest vein. Close by it goes by the distance across the vein,
// which runs evenly through its middle; the plain distance has a kink there that the volume's grid blurs into beads.
float asVeinOff(vec3 p, vec4 xform) {
  vec2 v = asVein(p, xform);
  return mix(abs(v.x) * kVeinHalf, v.y, smoothstep(0.012, 0.045, v.y));
}

// The veins' light at the ground `p` (0..1): `n` the mesh's normal there, `view` the way to the eye, `soft` the
// least width a vein is drawn with (object units), `salt` the rock's.
float asVeinLight(vec3 p, vec3 n, vec3 view, vec4 xform, float soft, uint salt) {
  if (xform.w <= 0.0) return 0.0;
  vec3 into = refract(-view, n, 1.0 / 1.6);
  float sum = 0.0;
  float was = 0.0;
  for (int i = 0; i < SCAN_STEPS; ++i) {
    float deep = kScanDepth * pow((float(i) + 1.0) / float(SCAN_STEPS), 1.7);
    float at = 0.5 * (was + deep);
    vec3 q = p + into * at;
    // The seams' own wander (asOre), and their lenses: swollen here, pinched out there
    vec4 w = asNoise(q * 4.3, salt + 201u);
    float wide = soft + 0.3 * at;
    float off = asVeinOff(q + 0.006 * w.yzw, xform) / wide;
    float lens = smoothstep(-0.35, 0.25, asNoise(q * 7.3, salt + 211u).x);
    sum += exp(-off * off - at / kScanFades) * mix(0.25, 1.0, lens) * (deep - was) / wide;
    was = deep;
  }
  return 1.0 - exp(-0.8 * sum);
}

// How much of a laser's gain from hitting a vein there is in the direction `dir` from the rock's middle, 0 to 1
// (MiningSystem:veinShare): `spots` the directions the deposit is worked from, `count` of them, `full` the cosine
// within which of one the laser takes its whole rate.
float asScanShare(vec3 dir, vec4 spots[24], int count, float full) {
  float best = -1.0;
  for (int i = 0; i < min(count, 24); ++i) best = max(best, dot(dir, spots[i].xyz));
  return smoothstep(2.0 * full - 1.0, full, best);
}

#endif
