#include fragment

/* -- A coarser level of the dust clouds' volume, one slice -------------------------
   Each texel the mean of the eight of the level below that it covers (one trilinear
   read where they meet). Rendered a z slice per pass, a cloud's slab at a time, so
   baking one cloud leaves the others' levels alone.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec4 cells;   // xyz this level's texels (the whole volume), w the slice
};

#group 3
uniform sampler3D below;   // the level below, alone

void main() {
  outColor = textureLod(below, (vec3(floor(uv * cells.xy), cells.w) + 0.5) / cells.xyz, 0.0);
}
