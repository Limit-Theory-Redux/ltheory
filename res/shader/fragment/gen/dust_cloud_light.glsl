#include fragment

/* -- How the star's light reaches into a dust cloud, one slice ----------------------
   For each cell of a coarse grid over the cloud's box, how much dust lies
   - r: between it and the star, all the way out of the cloud;
   - g: round it, the mean over six directions a little way out: what light
     scattered more than once has to have met.
   Both are the density (gen/dust_cloud) summed over the length in the cloud's own
   unit; include/dust_cloud turns them into optical depth. The star stands still as
   seen from a cloud on its orbit, so this is done once, and again where it moves.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec4 cells;    // xyz the grid's cells, w the slice
    vec4 half_;    // xyz half the box
    vec4 sun;      // xyz toward the star, in the cloud's axes
    vec4 slab;     // x the cloud's slab in the volume, y how many slabs it has, z texels of the density per side x,
                   // w per side z
};

#group 3
uniform sampler3D dustDensity;   // gen/dust_cloud

float densityAt(vec3 p, float across) {
  vec3 w = p / half_.xyz * 0.5 + 0.5;
  if (any(lessThan(w, vec3(0.0))) || any(greaterThan(w, vec3(1.0)))) return 0.0;
  float lod = clamp(log2(max(across * slab.z / (2.0 * half_.x), 1.0)), 0.0, 3.0);
  // Within its own slab, as include/dust_cloud's dustBaked
  float edge = 0.5 * exp2(ceil(lod)) / slab.w;
  w.z = (slab.x + clamp(w.z, edge, 1.0 - edge)) / slab.y;
  return textureLod(dustDensity, w, lod).r;
}

void main() {
  vec3 p = ((vec3(floor(uv * cells.xy), cells.w) + 0.5) / cells.xyz * 2.0 - 1.0) * half_.xyz;
  float cell = 2.0 * half_.x / cells.x;
  // Toward the star, each step longer than the last
  float tau = 0.0, s = 0.0, ds = cell * 0.6;
  float reach = 2.0 * length(half_.xyz);
  for (int i = 0; i < 32; i++) {
    if (s > reach) break;
    tau += densityAt(p + sun.xyz * (s + 0.5 * ds), ds) * ds;
    s += ds;
    ds *= 1.12;
  }
  float around = 0.0;
  for (int i = 0; i < 6; i++) {
    vec3 d = vec3(i / 2 == 0 ? 1.0 : 0.0, i / 2 == 1 ? 1.0 : 0.0, i / 2 == 2 ? 1.0 : 0.0) * ((i & 1) == 1 ? 1.0 : -1.0);
    float r = cell;
    for (int k = 0; k < 5; k++) {
      around += densityAt(p + d * r, r) * r / 6.0;
      r *= 1.8;
    }
  }
  outColor = vec4(tau, around, 0.0, 1.0);
}
