#include fragment
#include planet_detail

/* -- The ground's cells, one slice --------------------------------------------------
   A tiling volume of cells (Voronoi's), one centre at chance in each cube of a lattice, baked once
   (Modules/CelestialObjects/GroundNoise.cells; read by include/ground_marks): `size`^3 texels over `cells` lattice
   cubes a side, wrapped at the volume's edge so it repeats without a seam. A texel holds, at its centre, in cubes:
   x the distance to its cell's nearest border, yzw its place from its cell's centre.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
  int slice;  // z of the slice
  int size;   // texels a side
  int cells;  // lattice cubes a side
  uint salt;
};

// The centre in the cube `c`, well inside it, so its cube is known from it.
vec3 centreOf(vec3 c) {
  return c + 0.12 + 0.76 * cellHash(mod(c, float(cells)), salt);
}

void main() {
  vec3 q = (vec3(gl_FragCoord.xy, float(slice) + 0.5)) * float(cells) / float(size);
  vec3 i = floor(q);
  vec3 own = vec3(0.0), ownCube = vec3(0.0);
  float near = 1e9;
  for (int k = 0; k < 27; ++k) {
    vec3 c = i + vec3(float(k % 3), float((k / 3) % 3), float(k / 9)) - 1.0;
    vec3 r = centreOf(c);
    float d = dot(q - r, q - r);
    if (d < near) { near = d; own = r; ownCube = c; }
  }
  float border = 1e9;
  for (int k = 0; k < 125; ++k) {
    vec3 o = vec3(float(k % 5), float((k / 5) % 5), float(k / 25)) - 2.0;
    if (dot(o, o) < 0.5) continue;
    vec3 r = centreOf(ownCube + o);
    border = min(border, dot(0.5 * (own + r) - q, normalize(r - own)));
  }
  outColor = vec4(max(border, 0.0), q - own);
}
