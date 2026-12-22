#include fragment
#include draw_block
#include terrain_place

/* -- Where things stand on a terrain patch, debug view ------------------------------
   include/terrain_place's `drawnGround` over an even grid of places on a patch, a texel each: its ground there
   relative to the patch's centre on the sphere (planet radii), for a test to compare with the patch's own
   triangles (`TerrainRocksTest`). The DrawBlock is the patch's (vertex/terrain), with
     drawUser[0]  x: the places a side
----------------------------------------------------------------------------- */

void main() {
  outColor = vec4(drawnGround(gl_FragCoord.xy / drawUser[0].x * drawUser[1].z), 1.0);
}
