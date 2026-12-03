#include common

in vec2 vQuad;
flat in vec4 vColor;

layout(location = 0) out vec4 outColor;

void main() {
  float r2 = dot(vQuad, vQuad);
  float g = exp(-r2 * 3.2) * (1.0 - smoothstep(0.8, 1.0, r2));
  outColor = vec4(vColor.rgb * vColor.a * g * 0.15, 0.0);
}
