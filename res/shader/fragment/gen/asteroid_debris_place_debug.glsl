#include fragment
#define DB_DEBUG
#include asteroid_debris

/* -- Asteroid debris placement, debug view ------------------------------------------
   gen/asteroid_debris_place with one part of what decides where the rocks are
   alone (DebrisParams fieldParams.z; AsteroidDebrisSystem.setDebugMode).
----------------------------------------------------------------------------- */

layout(location = 1) out vec4 outTurn;

void main() {
  dbPlaceTexel(ivec2(gl_FragCoord.xy), outColor, outTurn);
}
