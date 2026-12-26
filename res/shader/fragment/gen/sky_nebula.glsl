#include fragment
#include math
#include gamma

#group 2
layout(std140) uniform Params {
    vec4 genLook;   // face data written by TexGen.Cube (must stay the first three members)
    vec4 genUp;
    vec4 genSize;   // x = face size in pixels
    vec4 skyBank[4];
    vec4 skyFlat[4];
    vec4 skyStar[4];
    vec4 skyShine[4];
    vec4 skySeed;
    vec4 skyLook;
    vec4 skyHot;    // rgb the gas's hue near a star, w how far a star has cleared its hollow
    vec4 skyBody;   // between; w how wide the band of far stars is
    vec4 skyEdge;   // where its light runs out; w how much dust lies in the band
    vec4 skyBand;   // xyz the axis of the band of far stars round the sky, w how bright it is
    vec4 skyBack;   // rgb the light behind it all, w how bright the whole sky is
    vec4 skySun;    // xyz the way to the system's own star, w how bright it is in the sky (0: drawn elsewhere)
    float onlyThrough; // 1: writes how much light comes through the gas from behind it, 0: the sky
};
#group 3
uniform sampler3D fogNoise;    // gen/fog_noise
uniform sampler3D lightVolume; // gen/sky_light: how much of each star's light reaches a place

#define skyClear skyHot.w
#include texcube
#include sky_nebula

/* A system's sky (include/sky_nebula): every direction marched from the eye outward through the gas, HDR. */

const int kSteps = 176;
const float kNear = 0.25;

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

// `through`: how much of the light from behind the gas comes through it.
vec3 sky(vec3 dir, float px, out vec3 through) {
  vec3 light = vec3(0.0);
  through = vec3(1.0);
  float t = kNear;
  for (int i = 0; i < kSteps; i++) {
    if (t > SKY_BOX) break;
    vec3 p = dir * t;
    float inside = skyInside(p, vec3(0.0));
    // Long steps where no gas can be
    // What is finer than a step would come out as grain
    float rho = skyGas(p, max(px * t, 0.007), 1.0);
    float dt = mix(0.018, 0.008, smoothstep(0.3, 1.5, rho)) + 0.35 * max(SKY_RIM - inside, 0.0);
    if (rho > 1e-3) {
      vec4 reach = textureLod(lightVolume, p / (2.0 * SKY_BOX) + 0.5, 0.0);
      float dust = skyDust(rho);
      vec3 lit = vec3(0.0), toward = vec3(0.0);
      float flux = 0.0, most = 0.0;
      for (int k = 0; k < SKY_STARS; k++) {
        float R = skyStar[k].w;
        if (R <= 0.0) continue;
        vec3 to = skyStar[k].xyz - p;
        float r2 = dot(to, to);
        float fall = R * R / (r2 + 0.6 * R * R) * reach[k];
        // Dust throws light on ahead
        float c = -dot(to, dir) / sqrt(r2 + 1e-4);
        lit += skyShine[k].rgb * (fall * 0.64 / pow(1.36 - 1.2 * c, 1.5));
        flux += skyShine[k].w * fall;
        if (fall > most) {
          most = fall;
          toward = to / sqrt(r2 + 1e-4);
        }
      }
      if (most > 0.01) {
        // What lies just before a place, finer than the light's volume holds: the near side is lit, the lee is not
        float seen = exp(-0.06 * skyDust(skyGas(p + toward * 0.012, 0.006, 1.0)));
        lit *= seen;
        flux *= seen;
      }
      float ion = skyIonized(rho, flux);
      float heat = flux / (flux + 1.2);
      vec3 hue = mix(skyEdge.rgb, skyBody.rgb, smoothstep(0.05, 0.45, heat));
      hue = mix(hue, skyHot.rgb, smoothstep(0.45, 0.9, heat));
      vec3 glow = hue * (skyLook.z * min(rho * rho, 40.0) * ion * ion);
      vec3 sent = glow + lit * skyBody.rgb * (skyLook.w * 1.2 * dust);
      vec3 gone = exp(-dust * dt * vec3(0.75, 1.0, 1.3));
      light += through * sent * dt;
      through *= gone;
      if (through.g < 0.01) break;
    }
    t += dt;
  }
  return skyBack.w * (light + through * farStars(dir, px));
}

// The system's own star, for a sky that holds it: a glow round where it stands.
vec3 sunGlow(vec3 dir) {
  float off = max(0.0, 1.0 - dot(dir, skySun.xyz));
  return skyHot.rgb * (skySun.w * (8.0 * exp(-sqrt(4096.0 * off)) + 0.4 * exp(-sqrt(sqrt(65536.0 * off)))));
}

void main() {
  vec3 through;
  vec3 c = sky(cubeMapDir(uv), 2.0 / genSize.x, through);
  if (onlyThrough > 0.5) {
    outColor = vec4(through, 1.0);
    return;
  }
  // Kept in display gamma, as its readers take it
  outColor = vec4(gamma(c + through * sunGlow(cubeMapDir(uv))), 1.0);
}
