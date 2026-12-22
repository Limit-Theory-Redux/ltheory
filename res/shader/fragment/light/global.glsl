#include fragment
#include color
#include deferred
#include gamma
#include math
#include ship_brdf


in vec3 worldOrigin;
in vec3 worldDir;

#group 3
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;
uniform sampler2D texAlbedo;

// Ship hulls (ship_brdf): the nebula's light on paint, its reflection in the
// gloss, and the fill that stands in for everything else out there.
const float kShipSky = 1.0;
const float kShipMirror = 2.2;
const vec3 kShipFill = vec3(0.108, 0.132, 0.182);

float roughnessToLOD (float r) {
  return 8.0 * (pow(2.0, r) - 1.0);
}

void main () {
  vec4 normalMat = texture(texNormalMat, uv);
  float depth = texture(texDepth, uv).x;
  vec3 N = decodeNormal(normalMat.xy);
  float rough = normalMat.z;
  float mat = normalMat.w;
  vec3 pos = worldOrigin + depth * normalize(worldDir);
  vec3 V = normalize(pos - eye);
  vec3 R = normalize(reflect(V, N));

  vec3 light = vec3(0.0);

  if (mat == Material_Diffuse) {
    vec3 envDiff = linear(textureLod(irMap, N, 8.0).xyz);
    float r = clamp(rough, 0.25, 1.0);
    float sheenMask = smoothstep(0.99, 0.78, r);
    if (sheenMask > 0.0) {
      float NdotV = clamp(dot(N, -V), 0.001, 1.0);
      vec3 envSpec = linear(textureLod(irMap, R, roughnessToLOD(r)).xyz);
      envSpec /= 1.0 + 0.5 * max(envSpec.r, max(envSpec.g, envSpec.b));
      vec3 F = shipEnvReflectance(vec3(0.04), r, NdotV);
      vec3 albedo = max(textureLod(texAlbedo, uv, 0.0).rgb, vec3(0.08));
      light += envDiff * (1.0 - F * sheenMask) + (envSpec * F * sheenMask) / albedo;
    } else {
      light += envDiff;
    }
  }

  else if (mat == Material_Metal) {
    float NdotV = clamp(dot(N, -V), 0.001, 1.0);
    float r = clamp(rough, 0.18, 0.98);
    float fresnel = pow(max(1.0 - NdotV, 1e-4), 4.0) * (1.0 - r * 0.60);
    vec3 envDiff = linear(textureLod(irMap, N, 8.0).xyz);
    vec3 envSpec = linear(textureLod(irMap, R, roughnessToLOD(r)).xyz);
    // Weathered hull plates rely on soft hemisphere irradiance (never chrome);
    // bare-alloy scuffs and grazing armor bevels catch controlled env sheen.
    float specWeight = clamp((1.0 - r) * 0.52 + fresnel * 0.38, 0.05, 0.66);
    light += mix(envDiff * 0.72, envSpec * 0.88, specWeight);
  }

  else if (isShip(mat)) {
    vec4 surface = texture(texAlbedo, uv);
    vec3 albedo = shipAlbedo(surface.rgb);
    float metal = shipMetalness(mat);
    float NdotV = clamp(dot(N, -V), 0.001, 1.0);
    float r = clamp(rough, 0.16, 0.95);
    // The nebula, bounded: an environment map can contain the star itself.
    vec3 sky = linear(textureLod(irMap, N, 8.0).xyz);
    vec3 mirror = linear(textureLod(irMap, R, roughnessToLOD(r)).xyz);
    sky /= 1.0 + max(sky.r, max(sky.g, sky.b));
    mirror /= 1.0 + 0.5 * max(mirror.r, max(mirror.g, mirror.b));
    // A cool fill keeps the unlit side legible against black space (a
    // stern seen with the star ahead is all unlit side): weaker from below,
    // so the hull keeps a dark belly, stronger toward the silhouette, so a
    // shape in shadow still reads as one.
    float graze = pow(1.0 - NdotV, 3.0);
    vec3 fill = kShipFill * (0.62 + 0.38 * N.y + 0.9 * graze);
    vec3 fillMirror = kShipFill * (0.62 + 0.38 * R.y);
    vec3 matte = (sky * kShipSky + fill) * shipMatte(metal);
    vec3 gloss = (mirror * kShipMirror + fillMirror) * shipEnvReflectance(shipF0(albedo, metal), r, NdotV);
    light += surface.a * (matte + gloss / albedo);
  }

  else if (mat == Material_NoShade) {
    light += vec3(1.0);
  }

  outColor = vec4(light, 1.0);
}
