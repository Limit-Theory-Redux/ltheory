#include fragment

/* -- A dust cloud's density, one slice ----------------------------------------------
   The dust of one cloud (Modules/Rendering/Systems/DustCloudVolumes) in the box
   round it, `cells` texels, rendered a z slice per pass into its slab of the
   clouds' volume. include/dust_cloud reads it.

   Lengths are in the cloud's own unit (its size): x along its orbit, y across the
   orbit's plane, z toward the body it orbits.

   How it lies follows what dust in space is seen to do:
   - it has no surface and no puffs. The logarithm of its density varies about as
     much at every size (a spectrum near k^-2.9, as interstellar dust maps show), so
     octaves of equal strength are summed and raised to a power: broad faint
     stretches, few dense places;
   - it gathers into threads that thin out from their middle as 1 / (1 + (r / r0)^2).
     A thread runs where two independent fields cross zero together, which is a curve;
   - the orbit's shear draws everything out along x (`shear`), a lot in a young
     collision's trail: parallel streaks;
   - the whole is a soft body with no edge: a bowed cigar (`bow`), or with `taper` a
     trail with a dense head at +x that widens and thins out behind it.

   The octaves finer than a texel are left out: include/dust_cloud multiplies them
   in where a pixel can show them, about a mean of one.

   outColor: r the density (1 is a cloud's typical middle)
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec4 cells;    // xyz the box's texels, w the slice
    vec4 half_;    // xyz half the box, w where its middle lies along z
    vec4 body;     // xyz the body's radii, w its bow
    vec4 seed;     // xyz where in the noise the cloud lies, w how far the shear draws it out
    float taper;   // 0 a cigar .. 1 a trail behind a head
};

#group 3
uniform sampler3D fogNoise;   // fragment/gen/fog_noise: r and a two smooth fields

vec4 noiseAt(vec3 x, float footprint) {
  return textureLod(fogNoise, x * 0.125, log2(max(footprint * 16.0, 1.0)));
}

// How much dust the body holds at p: soft everywhere, nothing far out.
float cover(vec3 p) {
  vec3 q = vec3(p.x, p.y, p.z - body.w * p.x * p.x) / body.xyz;
  float cigar = exp(-1.1 * q.x * q.x);
  // Behind the head: thinner as it spreads
  float v = 1.3 - q.x;
  float wide = mix(0.35, 1.15, clamp(v / 2.6, 0.0, 1.0));
  float trail = smoothstep(-0.15, 0.25, v) * exp(-0.8 * max(v, 0.0)) * 0.45 / (wide * wide);
  float w = mix(1.0, wide, taper);
  return mix(cigar, trail, taper) * exp(-1.1 * (q.y * q.y + q.z * q.z) / (w * w));
}

const float DUST_BIG = 0.3788;      // the cell of the large forms, in the cloud's unit

void main() {
  vec3 cell = vec3(floor(uv * cells.xy), cells.w) + 0.5;
  vec3 u = cell / cells.xyz * 2.0 - 1.0;           // -1..1 in the box
  vec3 p = u * half_.xyz + vec3(0.0, 0.0, half_.w);
  float texel = 2.0 * max(half_.x / cells.x, max(half_.y / cells.y, half_.z / cells.z));

  vec3 q = vec3(p.x / seed.w, p.yz) + seed.xyz;
  vec4 big = noiseAt(q / (DUST_BIG * 2.4), texel / DUST_BIG);
  vec3 warp = vec3(big.a, big.r, 1.0 - big.a) - 0.48;
  float e = cover(p + warp * vec3(1.06, 0.49, 0.68) * min(body.xyz / vec3(1.25, 0.42, 0.62), vec3(1.0)));
  // Nothing left at the box's sides
  vec3 side = smoothstep(vec3(1.0), vec3(0.86), abs(u));
  e *= side.x * side.y * side.z;
  if (e < 2e-4) {
    outColor = vec4(0.0);
    return;
  }

  // The logarithm of the density: the octaves a texel can hold
  float g = 0.0, f = 1.0;
  for (int i = 0; i < 3; i++) {
    vec4 t = noiseAt(q / (DUST_BIG * 1.5) * f + warp * (0.6 * f) + vec3(1.7, 2.3, 0.9) * float(i),
                     texel * f / (DUST_BIG * 1.5));
    g += ((i & 1) == 1 ? t.a - 0.48 : t.r - 0.48) * (i < 2 ? 7.04 : 5.81);
    f *= 2.07;
  }
  // The threads, at three sizes
  float th = 0.0, s = 1.0;
  for (int i = 0; i < 3; i++) {
    vec4 t = noiseAt(q / (DUST_BIG * 1.9) * s + warp * 1.5 + vec3(5.1 * float(i) + 0.4, 1.3 * float(i), 3.7 * float(i)),
                     texel * s / (DUST_BIG * 1.9));
    float n1 = (t.r - 0.47) * 8.0, n2 = (t.a - 0.47) * 8.0;
    th += (i == 0 ? 1.0 : (i == 1 ? 0.6 : 0.35)) / (1.0 + 6.0 * (n1 * n1 + 0.55 * n2 * n2));
    s *= 2.3;
  }
  outColor = vec4(min(exp(g - 0.61) * (0.03 + 5.5 * th * th * th) * e, 500.0), 0.0, 0.0, 1.0);
}
