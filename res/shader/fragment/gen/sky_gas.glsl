#include fragment
#include math
#include sky_params
#include texcube
#group 3
uniform sampler3D fogNoise;    // gen/fog_noise
uniform sampler3D lightVolume; // gen/sky_light: how much of each star's light reaches a place

/* The gas of a system's sky (include/sky_nebula): every direction marched from the eye outward through it.
   rgb the light it sends, linear, a how much of the green light behind it comes through (skyThrough). The gas has
   no form finer than its steps, several texels of the finished sky wide, so this map is coarser than that one. */

#include sky_nebula

const int kSteps = 176;
const float kNear = 0.25;

void main() {
  vec3 dir = cubeMapDir(uv);
  float px = 2.0 / genSize.x;
  vec3 light = vec3(0.0);
  float through = 1.0; // of green light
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
      light += skyThrough(through) * sent * dt;
      through *= exp(-dust * dt);
      if (through < 0.01) break;
    }
    t += dt;
  }
  outColor = vec4(light, through);
}
