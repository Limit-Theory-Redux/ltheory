#include fragment
#include planet_detail

/* -- The clouds' noise volume, one slice --------------------------------------------
   What gives a planet's clouds their shape close up (include/planet_weather), baked once into a tiling volume
   (`CloudNoise`) of `size`^3 texels:
     x  billows: smooth noise swollen by cells (Schneider and Vos 2015's Perlin-Worley), `cells` a side;
     y  finer cells, for the edges' wisps, `4 * cells` a side and twice that;
     w  the smooth noise alone, for what the winds draw out (fronts, high cloud).
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
  int slice;  // z of the slice
  int size;   // texels a side
  int cells;  // the billows' cells a side
  uint salt;
};

// Gradient noise at `p` (cells), repeating every `period` cells: about -1..1.
float smoothTile(vec3 p, float period, uint s) {
  vec3 i = floor(p), f = p - i;
  vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  float n[8];
  for (int k = 0; k < 8; ++k) {
    vec3 o = vec3(float(k & 1), float((k >> 1) & 1), float(k >> 2));
    n[k] = dot(cellHash(mod(i + o, period), s) * 2.0 - 1.0, f - o);
  }
  return 1.6 * mix(mix(mix(n[0], n[1], u.x), mix(n[2], n[3], u.x), u.y),
                   mix(mix(n[4], n[5], u.x), mix(n[6], n[7], u.x), u.y), u.z);
}

// One less the distance to the nearest of a point in each cell, repeating every `period` cells: 0..1.
float cellTile(vec3 p, float period, uint s) {
  vec3 i = floor(p), f = p - i;
  float d = 1.0;
  for (int z = -1; z <= 1; ++z)
    for (int y = -1; y <= 1; ++y)
      for (int x = -1; x <= 1; ++x) {
        vec3 o = vec3(float(x), float(y), float(z));
        vec3 r = o + cellHash(mod(i + o, period), s) - f;
        d = min(d, dot(r, r));
      }
  return 1.0 - sqrt(d);
}

void main() {
  vec3 p = vec3(gl_FragCoord.xy, float(slice) + 0.5) / float(size);
  float c = float(cells);
  float smooth0 = 0.55 * smoothTile(p * c, c, salt) + 0.3 * smoothTile(p * c * 2.0, c * 2.0, salt + 1u)
                + 0.15 * smoothTile(p * c * 4.0, c * 4.0, salt + 2u);
  float billow = 0.625 * cellTile(p * c, c, salt + 3u) + 0.25 * cellTile(p * c * 2.0, c * 2.0, salt + 4u)
               + 0.125 * cellTile(p * c * 4.0, c * 4.0, salt + 5u);
  float s = clamp(0.5 + 0.9 * smooth0, 0.0, 1.0);
  float x = clamp((s - (billow - 1.0)) / (2.0 - billow), 0.0, 1.0);
  float y = 0.65 * cellTile(p * c * 4.0, c * 4.0, salt + 6u) + 0.35 * cellTile(p * c * 8.0, c * 8.0, salt + 7u);
  outColor = vec4(x, y, billow, s);
}
