/* -- Asteroid debris rocks (AsteroidDebrisSystem) -----------------------------------
   One instance per slot of a rock tier (include/asteroid_debris): the slot's
   copy nearest the camera. Nothing is stored per rock: place, size, turn and
   tint all come from hashes of the slot and its copy's lattice cell. A slot
   that is not there, or not in this draw's LOD band (fadeParams.z: 0 all, 1
   nearer than fadeParams.y, 2 from there on), collapses to a point outside
   the view.
----------------------------------------------------------------------------- */

#include vertex
#include asteroid_debris

layout(location = 10) in uint instanceIndex;

out float vertScale;
out float vertJitter;
out vec4 vSurfA;
out vec4 vSurfB;
out vec4 vSurfC;

void main() {
  VS_BEGIN
  vec3 wp, wn, centre;
  float s, jitter;
  dbRockVertex(instanceIndex, vertex_position, vertex_normal, wp, wn, centre, s, jitter);

  float d = length(centre);
  float band = fadeParams.z;
  bool inBand = band < 0.5 || (band < 1.5 ? d < fadeParams.y : d >= fadeParams.y);
  vertScale = s;
  vertJitter = jitter;
  vSurfA = surfA;
  vSurfB = surfB;
  vSurfC = surfC;
  if (s <= 0.0 || !inBand) {
    gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
    pos = vec3(0.0);
    normal = vec3(0.0, 0.0, 1.0);
    return;
  }
  normal = wn;
  pos = wp;
  gl_Position = mProj * (mView * vec4(wp, 1.0));
  VS_END
}
