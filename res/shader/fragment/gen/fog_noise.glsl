#include fragment
#include lattice_noise

/* -- The space fog's noise volume, one slice ---------------------------------------
   A tiling volume of noise for light/fog_fill, baked once (RenderCoreSystem:
   fogNoise): `size`^3 texels, rendered a z slice per pass. Each channel tiles
   on its own lattice, wrapped at the volume's edge, so the volume repeats
   without a seam. The base cell is a sixteenth of the volume's side ("a
   cell" below); light/fog_fill reads it in cells (the volume repeats every 8).

   r: smooth fBm, four octaves (cells of 1, 1/2, 1/4, 1/8): the haze's wisps,
      the storms' lumps, the clouds' large forms
   g: ridged fBm, four octaves: sharp creases where the noise crosses its
      middle, folded into networks of filaments and sheets (the nebulae's gas)
   b: billows: one minus the distance to the nearest of a point scattered per
      cell (Worley), two octaves: round lumps with sharp valleys between
   a: a second smooth fBm, independent of r: warping, colour, dust
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    int slice;   // z of the slice
    int size;    // texels per side of the volume
};

// The lattice value of cell c, wrapped to `m` cells per side.
float wrappedValue(ivec3 c, int m, uint salt) {
  ivec3 mm = ivec3(m);
  return latticeValue(((c % mm) + mm) % mm, salt);
}

// Value noise on a lattice of `n` cells per side, wrapped (tiling over the volume).
float tiledValue(vec3 v, float n, uint salt) {
  vec3 q = v * n;
  vec3 fl = floor(q);
  vec3 f = q - fl;
  f = f * f * (3.0 - 2.0 * f);
  int m = int(n);
  ivec3 c = ivec3(fl);
  float s0 = wrappedValue(c, m, salt);
  float s1 = wrappedValue(c + ivec3(1, 0, 0), m, salt);
  float s2 = wrappedValue(c + ivec3(0, 1, 0), m, salt);
  float s3 = wrappedValue(c + ivec3(1, 1, 0), m, salt);
  float s4 = wrappedValue(c + ivec3(0, 0, 1), m, salt);
  float s5 = wrappedValue(c + ivec3(1, 0, 1), m, salt);
  float s6 = wrappedValue(c + ivec3(0, 1, 1), m, salt);
  float s7 = wrappedValue(c + ivec3(1, 1, 1), m, salt);
  return mix(mix(mix(s0, s1, f.x), mix(s2, s3, f.x), f.y),
             mix(mix(s4, s5, f.x), mix(s6, s7, f.x), f.y), f.z);
}

// Billows: 1 - distance to the nearest feature point (one per cell, wrapped), in cells.
float tiledBillow(vec3 v, float n, uint salt) {
  vec3 q = v * n;
  ivec3 c = ivec3(floor(q));
  int m = int(n);
  ivec3 mm = ivec3(m);
  float best = 2.0;
  for (int i = 0; i < 27; i++) {
    ivec3 cell = c + ivec3(i % 3, (i / 3) % 3, i / 9) - ivec3(1);
    ivec3 w = ((cell % mm) + mm) % mm;
    vec3 pt = vec3(cell) + vec3(latticeValue(w, salt), latticeValue(w, salt ^ 0x5bd1u), latticeValue(w, salt ^ 0x9e37u));
    best = min(best, length(pt - q));
  }
  return clamp(1.0 - best, 0.0, 1.0);
}

void main() {
  // The texel's centre in the volume, 0..1
  vec3 v = (vec3(floor(uv * float(size)), float(slice)) + 0.5) / float(size);
  float cells = float(size) / 16.0; // base cells per side

  float r = 0.0, g = 0.0, a = 0.0;
  float n = cells, weight = 0.5;
  for (int o = 0; o < 4; o++) {
    uint so = uint(o) * 0x1000193u;
    r += weight * tiledValue(v, n, 0x51a3u ^ so);
    float ridge = 1.0 - abs(2.0 * tiledValue(v, n, 0x2c1bu ^ so) - 1.0);
    g += weight * ridge * ridge;
    a += weight * tiledValue(v, n, 0x7b1du ^ so);
    n *= 2.0;
    weight = o == 0 ? 0.25 : (o == 1 ? 0.15 : 0.1);
  }
  float b = 0.65 * tiledBillow(v, cells, 0x91a7u) + 0.35 * tiledBillow(v, cells * 2.0, 0x3c5fu);
  outColor = vec4(r, g, b, a);
}
