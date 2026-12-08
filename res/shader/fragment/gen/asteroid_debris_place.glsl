#include fragment
#include asteroid_debris

/* -- Asteroid debris placement -------------------------------------------------------
   Once a frame per rock tier (AsteroidDebrisSystem): two pixels per slot (x) and
   one row per shape (y) of the tier, each slot its rock as dbPlace has it, into
   two RGBA32F targets that the rock and shadow vertex shaders fetch instead of
   placing the rock at every vertex: target 0 holds the centre and size (even
   pixel) and the squash and tint (odd pixel), target 1 the turn (even pixel).
----------------------------------------------------------------------------- */

layout(location = 1) out vec4 outTurn;

void main() {
  dbPlaceTexel(ivec2(gl_FragCoord.xy), outColor, outTurn);
}
