#include fragment

/* -- The detail, over time ----------------------------------------------------------
   light/fog_detail marches each pixel at another depth along its steps each
   frame, so one frame's detail is grainy. This pass blends it with the frames
   before: the previous result where it saw the same point (reprojected at the
   distance the detail lies at, with the previous frame's view), kept within what
   this frame holds round the pixel (its 3x3 neighbourhood), so a still view
   converges to a smooth one and a moving one doesn't smear.

   outColor: light/fog_detail's outColor, accumulated
----------------------------------------------------------------------------- */

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    // The previous frame: its view-projection (rows, camera-relative to its eye) and
    // xyz the eye's move since (world units); w how much of the history to keep (0: none)
    vec4 prevViewProj[4];
    vec4 eyeMove;
};

#group 3
uniform sampler2D texCurrent; // light/fog_detail: outColor
uniform sampler2D texDist;    // light/fog_detail: outDist
uniform sampler2D texHistory; // this pass's result the frame before

void main() {
  ivec2 size = textureSize(texCurrent, 0);
  ivec2 px = clamp(ivec2(uv * vec2(size)), ivec2(0), size - 1);
  vec4 current = texelFetch(texCurrent, px, 0);
  outColor = current;
  if (eyeMove.w <= 0.0) return;

  // Where this pixel's detail was the frame before
  float t = texelFetch(texDist, px, 0).x;
  vec4 q = vec4(normalize(worldDir) * t + eyeMove.xyz, 1.0);
  vec4 clip = vec4(dot(prevViewProj[0], q), dot(prevViewProj[1], q), dot(prevViewProj[2], q), dot(prevViewProj[3], q));
  if (clip.w <= 0.0) return;
  vec2 at = clip.xy / clip.w * 0.5 + 0.5;
  if (any(lessThan(at, vec2(0.0))) || any(greaterThan(at, vec2(1.0)))) return;
  vec4 history = textureLod(texHistory, at, 0.0);
  // A history that isn't a number (NaN fails x == x) is dropped: blended in, it would stay forever.
  if (!all(equal(history, history))) return;

  // Kept within what this frame holds round the pixel
  vec4 lo = current, hi = current;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      vec4 n = texelFetch(texCurrent, clamp(px + ivec2(x, y), ivec2(0), size - 1), 0);
      lo = min(lo, n);
      hi = max(hi, n);
    }
  }
  outColor = mix(current, clamp(history, lo, hi), eyeMove.w);
}
