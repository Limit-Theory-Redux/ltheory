#include fragment
#include math
#include gamma
#include sky_params
#include texcube
#group 3
uniform sampler3D fogNoise; // gen/fog_noise
uniform samplerCube gas;    // gen/sky_gas

#include sky_nebula

/* A system's sky, HDR: its gas (gen/sky_gas) before the light of the stars too far to be told apart. */

// The light of all the stars too far and faint to be told apart: a band round the sky, in clouds.
vec3 farStars(vec3 dir, float px) {
  float off = dot(dir, skyBand.xyz);
  vec4 clouds = skyNoise(dir * 3.0 + skySeed.zxy, px * 3.0);
  vec4 fine = skyNoise(dir * 13.0 + skySeed.yzx + (clouds.rga - 0.5) * 3.0, px * 13.0);
  float lump = exp(3.2 * (clouds.r - 0.5) + 2.0 * (fine.a - 0.5));
  float band = exp(-pow2(off / (skyBody.w * (0.13 + 0.22 * clouds.a))));
  // Dust in the band's own plane, torn into lanes, before most of its stars
  float plane = off + 0.22 * (clouds.a - 0.5);
  float lane = smoothstep(0.35, 0.7, fine.g + 0.7 * (clouds.g - 0.42)) * exp(-pow2(plane / (0.09 * skyBody.w)));
  vec3 gone = exp(-skyEdge.w * lane * vec3(0.75, 1.0, 1.3));
  return skyBack.rgb * (0.012 + skyBand.w * band * lump * gone);
}

// The light that lies over the whole sky, so that its darkest parts are a deep colour and not black: between
// the sky's edge colour and that of the light behind it, both as bright, drifting slowly from one to the other.
vec3 floorLight(vec3 dir, float px) {
  const vec3 green = vec3(0.2126, 0.7152, 0.0722);
  vec4 drift = smoothstep(0.3, 0.7, skyNoise(dir * 0.6 + skySeed.zyx, px * 0.6));
  vec3 deep = skyEdge.rgb / max(dot(skyEdge.rgb, green), 1e-3);
  vec3 pale = skyBack.rgb / max(dot(skyBack.rgb, green), 1e-3);
  return mix(deep, pale, 0.3 + 0.5 * drift.g) * (skyFloor * (0.7 + 0.6 * drift.r));
}

// The system's own star, for a sky that holds it: a glow round where it stands.
vec3 sunGlow(vec3 dir) {
  float off = max(0.0, 1.0 - dot(dir, skySun.xyz));
  return skyHot.rgb * (skySun.w * (8.0 * exp(-sqrt(4096.0 * off)) + 0.4 * exp(-sqrt(sqrt(65536.0 * off)))));
}

void main() {
  vec3 dir = cubeMapDir(uv);
  // A sky smaller than the gas's map reads it blurred to its own texels
  float lod = max(log2(float(textureSize(gas, 0).x) / genSize.x), 0.0);
  vec4 held = textureLod(gas, dir, lod);
  vec3 through = skyThrough(held.a);
  if (onlyThrough > 0.5) {
    outColor = vec4(through, 1.0);
    return;
  }
  vec3 c = skyBack.w * (held.rgb + through * farStars(dir, 2.0 / genSize.x));
  // Dust keeps some of the floor before it: a dark cloud is darker than the sky round it, but not black
  c += floorLight(dir, 2.0 / genSize.x) * (0.4 + 0.6 * through);
  // Kept in display gamma, as its readers take it
  outColor = vec4(gamma(c + through * sunGlow(dir)), 1.0);
}
