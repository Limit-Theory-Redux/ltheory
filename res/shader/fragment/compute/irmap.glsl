#version 330

#include gamma

in vec2 uv;
out vec4 outColor;

#group 2
layout(std140) uniform Params {
    vec4 genLook;
    vec4 genUp;
    float angle;
    int samples;
};
#define cubeLook genLook.xyz
#define cubeUp genUp.xyz

const float kMinWeight = 1e-6;

vec3 cubeMapDir(vec2 uv) {
  uv = 2.0 * uv - vec2(1.0, 1.0);
  vec3 cubeRight = normalize(cross(cubeUp, cubeLook));
  return normalize(cubeLook + uv.x * cubeRight - uv.y * cubeUp);
}

#group 3
uniform samplerCube src;
uniform sampler2D sampleBuffer;

void main() {
  vec3 N = cubeMapDir(uv);
  vec3 T = normalize(cubeUp - N * dot(cubeUp, N));
  vec3 B = normalize(cross(N, T));
  vec3 c = vec3(0.0);
  float tw = 0.0;

  float invSamples = 1.0 / float(max(samples, 1));

  for (int i = 0; i < samples; ++i) {
    float u = (float(i) + 0.5) * invSamples;
    vec4 smp = textureLod(sampleBuffer, vec2(u, 0.5), 0.0);
    vec3 L = smp.x * T + smp.y * B + smp.z * N;

    float w = max(dot(N, L), 0.0);
    if (w > 0.0) {
      vec3 s = linear(max(textureLod(src, L, smp.w).rgb, vec3(0.0)));
      c += w * s;
      tw += w;
    }
  }

  vec3 avgColor = tw > kMinWeight ? (c / tw) : vec3(0.0);
  outColor = vec4(gamma(max(avgColor, vec3(0.0))), 1.0);
}
