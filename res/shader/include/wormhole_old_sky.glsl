#ifndef include_wormhole_old_sky
#define include_wormhole_old_sky

#include sky_lod

// The sky the ship left, the game's own skybox (`envMap`, kept to the end of the lane), in the frame the lane
// had as it began: the lane turns later, at the arrival gate, and does not turn it. Read coarsely: drawn out
// along the walls it is only colour.
vec3 laneOldSky(vec3 d) {
  vec3 z = normalize(drawUser[3].xyz);
  vec3 x = normalize(cross(drawUser[4].xyz, z));
  vec3 c = textureLod(envMap, x * d.x + cross(z, x) * d.y + z * d.z, skyLod(4.0)).rgb;
  return skyBrightness * linear(c);
}

#endif
