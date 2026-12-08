#include common

in vec2 vQuad;
flat in vec4 vColor;

layout(location = 0) out vec4 outColor;

void main() {
  float d = length(vQuad);
  if (d > 1.0) discard;
  gl_FragDepth = d;
  // Colour of the claim (black: a system no one holds, which keeps its space), and how far inside it.
  outColor = vec4(vColor.rgb, 1.0 - d);
}
