#include fragment
#include color
#include gamma
#include math
#include noise
#include exposure

/* The scene (srcBottom) with the UI drawn into the scene passes (srcTop) over
   it. The scene is exposed here, before the post-processing and the UI over it:
   the auto exposure's state (filter/exposure_adapt, include/exposure) scales it,
   the local exposure (filter/exposure_local) moves each pixel's off it and, with
   the eye dark adapted, the night look gives its dim parts the rods' grey. */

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
uniform sampler2D localExposure; // filter/exposure_local's grid (1 x 1, all 0: none)
uniform sampler2D depth;         // the scene's linear depth: a surface's over 0 and under half the far plane

// The local exposure's EV at the pixel: of its layer (surface or backdrop, as the meter tells them apart), from
// the four cells round it, each by how much of that layer it holds, so the ground's never bleeds into the sky's
// (.x), and how much of that layer the cells hold (.y)
vec2 layerEv(vec2 p, ivec2 size, bool surface) {
  vec2 g = p * vec2(size) - 0.5;
  ivec2 c0 = ivec2(floor(g));
  vec2 f = g - vec2(c0);
  float sum = 0.0, weight = 0.0;
  for (int j = 0; j < 2; j++) {
    for (int i = 0; i < 2; i++) {
      vec4 cell = texelFetch(localExposure, clamp(c0 + ivec2(i, j), ivec2(0), size - 1), 0);
      vec2 layer = surface ? cell.xy : cell.zw;
      float w = (i == 0 ? 1.0 - f.x : f.x) * (j == 0 ? 1.0 - f.y : f.y) * layer.y;
      sum += w * layer.x;
      weight += w;
    }
  }
  return vec2(weight > 1e-6 ? sum / weight : 0.0, weight);
}

// A small bright surface in the sky (a star's disc, which has a depth) is darkened no more than the sky it stands
// in: by its own cells alone it would go grey inside its glow.
float localEv(vec2 p) {
  ivec2 size = textureSize(localExposure, 0);
  ivec2 dsize = textureSize(depth, 0);
  float z = texelFetch(depth, clamp(ivec2(p * vec2(dsize)), ivec2(0), dsize - 1), 0).x;
  bool surface = z > 0.0 && z < 0.5 * farPlane;
  vec2 own = layerEv(p, size, surface);
  if (!surface || own.x >= 0.0) return own.x;
  float sky = layerEv(p, size, false).x;
  return mix(max(own.x, sky), own.x, smoothstep(0.1, 0.4, own.y));
}

void main() {
  vec3 cb = texture(srcBottom, uv).xyz;
  vec4 state = texelFetch(exposure, ivec2(0, 0), 0);
  cb *= exp2(state.y + localEv(uv));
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
