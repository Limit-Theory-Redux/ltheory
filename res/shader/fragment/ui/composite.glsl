#include fragment
#include color
#include gamma
#include math
#include noise

#group 3
uniform sampler2D srcBottom;
uniform sampler2D srcTop;

void main() {
  vec3 cb = texture(srcBottom, uv).xyz;
  vec4 ct = texture(srcTop, uv);
  ct.xyz = linear(max(ct.xyz, vec3(0.0)));
  float l = pow(saturate(1.5 * ct.w), 0.75);
  ct.z = pow(ct.z, 0.95);
  // A faint grain on the UI. The hash reaches 1.0 at a few pixels, where
  // log(0) is -inf and the UI's zero colour times it NaN; bloom's blur then
  // spread each into a box of darkened screen. Clamped off 0.
  ct.xyz *= 1.0 - 0.02 * log(max(1.0 - noise(gl_FragCoord.xy), 1e-4));
  vec3 c = cb * (1.0 - l) + ct.xyz;
  outColor = vec4(c, 1.0);
}
