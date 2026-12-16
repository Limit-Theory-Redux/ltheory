#include fragment
#include color
#include gamma
#include math
#include noise
#include exposure

/* The scene (srcBottom) with the UI drawn into the scene passes (srcTop) over
   it. The scene is exposed here, before the post-processing and the UI over it:
   the auto exposure's state (filter/exposure_adapt, include/exposure) scales it
   and, with the eye dark adapted, gives its dim parts the night look. */

#group 2
layout(std140) uniform Params {
  vec3 nightTint;      // the rods' colour (luminance 1)
  float nightStrength; // how much of the night look the adapted state's applies (0..1)
  float coneLo;        // the exposed luminance where the cones start to see colour again..
  float coneHi;        // ..and where they see it fully
};
#group 3
uniform sampler2D srcBottom;
uniform sampler2D srcTop;
uniform sampler2D exposure;

void main() {
  vec3 cb = texture(srcBottom, uv).xyz;
  vec4 state = texelFetch(exposure, ivec2(0, 0), 0);
  cb *= exp2(state.y);
  cb = exposureNight(cb, state.z * nightStrength, nightTint, coneLo, coneHi);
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
