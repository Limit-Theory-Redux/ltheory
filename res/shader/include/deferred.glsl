#include math

layout(location = 1) out vec4 outGBuffer1;
layout(location = 2) out vec4 outGBuffer2;

const float Material_SIZE       = 4.0;

const float Material_Diffuse = 0.0 / Material_SIZE;
const float Material_Metal   = 1.0 / Material_SIZE;
const float Material_Ship    = 1.5 / Material_SIZE;
const float Material_Ice     = 2.0 / Material_SIZE;
const float Material_NoShade = 3.0 / Material_SIZE;

vec2 encodeNormal(vec3 n) {
  float l1 = abs(n.x) + abs(n.y) + abs(n.z);
  vec2 p = n.xy / max(l1, 1e-6);
  vec2 s = step(vec2(0.0), p) * 2.0 - 1.0;
  vec2 folded = (1.0 - abs(p.yx)) * s;
  p = n.z < 0.0 ? folded : p;
  return p * 0.5 + 0.5;
}

vec3 decodeNormal(vec2 e) {
  vec2 f = clamp(e * 2.0 - 1.0, -1.0, 1.0);
  vec3 n = vec3(f.x, f.y, 1.0 - abs(f.x) - abs(f.y));
  float t = max(-n.z, 0.0);
  n.xy += mix(vec2(t), vec2(-t), step(vec2(0.0), n.xy));
  return normalize(n);
}

void setAlbedo(vec3 a) {
  outColor.xyz = a;
}

void setAlpha(float alpha) {
  outColor.w = alpha;
}

void setDepth() {
  outGBuffer2.x = length(pos - eye);
}

void setNormal(vec3 n) {
  outGBuffer1.xy = encodeNormal(n);
}

void setRoughness(float roughness) {
  outGBuffer1.z = roughness;
}

void setMaterial(float m) {
  outGBuffer1.w = m;
}
