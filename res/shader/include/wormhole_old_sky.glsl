#ifndef include_wormhole_old_sky
#define include_wormhole_old_sky

#include sky_lod

// The direction `d` of a frame that looks along `z` (unit), its up as near the world's as can be, in the world.
vec3 alongWay(vec3 z, vec3 d) {
  vec3 x = normalize(cross(abs(z.y) < 0.999 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), z));
  return x * d.x + cross(z, x) * d.y + z * d.z;
}

// The sky the ship left, the game's own skybox (`envMap`, kept to the end of the lane), looked at the way the
// lane went as it began: the lane turns later, at the arrival gate, and does not turn it. Read coarsely: drawn
// out along the walls it is only colour.
vec3 laneOldSky(vec3 d) {
  vec3 c = textureLod(envMap, alongWay(normalize(drawUser[3].xyz), d), skyLod(4.0)).rgb;
  return skyBrightness * linear(c);
}

#endif
