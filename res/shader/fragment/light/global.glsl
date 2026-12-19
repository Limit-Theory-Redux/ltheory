#include fragment
#include color
#include deferred
#include gamma
#include math


in vec3 worldOrigin;
in vec3 worldDir;

#group 3
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;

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
    light += linear(textureLod(irMap, N, 8.0).xyz);
  }

  else if (mat == Material_Metal || mat == Material_Ship) {
    float NdotV = clamp(dot(N, -V), 0.001, 1.0);
    float r = clamp(rough, 0.18, 0.98);
    float fresnel = pow(max(1.0 - NdotV, 1e-4), 4.0) * (1.0 - r * 0.60);
    vec3 envDiff = linear(textureLod(irMap, N, 8.0).xyz);
    vec3 envSpec = linear(textureLod(irMap, R, roughnessToLOD(r)).xyz);
    // Weathered hull plates rely on soft hemisphere irradiance (never chrome);
    // bare-alloy scuffs and grazing armor bevels catch controlled env sheen.
    float specWeight = clamp((1.0 - r) * 0.52 + fresnel * 0.38, 0.05, 0.66);
    light += mix(envDiff * 0.72, envSpec * 0.88, specWeight);
    if (mat == Material_Ship) {
      // An environment map can contain the star itself.
      light /= 1.0 + max(light.r, max(light.g, light.b));
      // Soft sky fill keeps the unlit side legible against black space.
      light += vec3(0.145, 0.185, 0.255) * (0.65 + 0.42 * N.y + 1.85 * fresnel);
    }
  }

  else if (mat == Material_NoShade) {
    light += vec3(1.0);
  }

  outColor = vec4(light, 1.0);
}
