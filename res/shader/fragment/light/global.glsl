#include fragment
#include color
#include deferred
#include gamma
#include math
#include space_fog


in vec3 worldOrigin;
in vec3 worldDir;

#group 3
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;
uniform sampler2D texAO;        // light/ssao: the share of the sky each point sees

#include ssao_upsample

// The nebula's ambient light, lifted a little: on its own it leaves a face
// turned from the star almost black. The ambient occlusion keeps the lift out
// of creases and contact points, so forms read without flattening the dark.
const float ambientScale = 2.5;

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
    light += ambientScale * linear(textureLod(irMap, N, 8.0).xyz) * ambientOcclusion(uv, depth);
  }

  else if (mat == Material_Metal) {
    #ifdef HIGHQ
      light += linear(textureLod(irMap, R, roughnessToLOD(rough)).xyz) * ambientOcclusion(uv, depth);
    #else
      light += linear(texture(envMap, R).xyz) * ambientOcclusion(uv, depth);
    #endif
  }

  else if (mat == Material_NoShade) {
    light += vec3(1.0);
  }

  outColor = vec4(light, 1.0);
}
