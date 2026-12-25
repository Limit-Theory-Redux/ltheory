#include fragment
#include deferred
#include gamma

#group 3
uniform sampler3D fogNoise; // gen/fog_noise: r smooth, g ridged, b billows, a a second smooth one

#include draw_block

// The sky the ship left, the game's own skybox (`envMap`, kept to the end of the lane), in the frame the lane
// had as it began: the lane turns later, at the arrival gate, and does not turn it. Read coarsely: drawn out
// along the walls it is only colour.
vec3 laneOldSky(vec3 d) {
  vec3 z = normalize(drawUser[3].xyz);
  vec3 x = normalize(cross(drawUser[4].xyz, z));
  return linear(textureLod(envMap, x * d.x + cross(z, x) * d.y + z * d.z, 4.0).rgb);
}
#define LANE_WALLS
#include wormhole_tunnel

/* The walls of a jump's lane (`Modules/Travel/Managers/LaneScene`, include/wormhole_tunnel), drawn on a
   shell round the eye, unlit and in HDR: it hides the scene behind it, whichever system that is, and the
   ship stands before it. Before the eye is through the way in, the tunnel shows only through that ring, and
   the system the ship leaves round it. The opening at the far end is black until the next system can show,
   then a hole; effect/wormhole_mist draws what fills it. */

void main() {
  vec3 V = normalize(vertPos);
  vec3 d = laneFrame(V);
  Lane w = laneNow();
  if (w.mouth > 0.0 && laneMouth(d, w) >= 1.0) discard;
  bool hole = w.ahead <= 0.0 || throughRing(d, w.aside, w.ahead) < 1.0;
  if (hole && w.cut) discard;
  float px = 2.0 / (mProj[1][1] * ubo_viewport.w);
  setAlbedo(hole ? vec3(0.0) : tunnelLight(d, w, px));
  setAlpha(1.0);
  float far = laneDepth(d, w);
  float view = -(mView * vec4(V * far, 0.0)).z;
  gl_FragDepth = sceneDepthAt(view);
  outGBuffer2.x = far;
  setNormal(-V);
  setRoughness(0);
  setMaterial(Material_NoShade);
}
