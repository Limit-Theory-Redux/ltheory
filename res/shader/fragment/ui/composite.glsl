#include fragment
#include color
#include gamma
#include math
#include hash

#group 3
uniform sampler2D srcBottom;
uniform sampler2D srcTop;

void main() {
  vec3 cb = texture(srcBottom, uv).xyz;
  vec4 ct = texture(srcTop, uv);
  ct.xyz = linear(ct.xyz);
  float l = pow(saturate(1.5 * ct.w), 0.75);
  ct.z = pow(ct.z, 0.95);
  float n = interleavedGradientNoise(gl_FragCoord.xy);
  ct.xyz *= 1.0 - 0.02 * log(max(1.0 - n, 1e-6));
  vec3 c = cb * (1.0 - l) + ct.xyz;
  outColor = vec4(c, 1.0);
}
