#include fragment

/* -- The detail, over time ----------------------------------------------------------
   light/fog_detail marches each pixel at another depth along its steps each
   frame, so one frame's detail is grainy. This pass blends it with the frames
   before: the previous result where it saw the same point (reprojected at the
   distance the detail lies at, with the previous frame's view), kept within what
   this frame holds round the pixel (its 3x3 neighbourhood), so a still view
   converges to a smooth one and a moving one doesn't smear; where the view moved
   the detail by more than a pixel, less of the history is kept, and the frame's
   samples round the pixel stand in for it.

   Marched sparsely (`sparse.z`), light/fog_detail covers each 2x2 of this pass's
   pixels with one of its own, marched through one of the four (`sparse.xy`), a
   different one each frame. That one blends the new sample with its history as
   above; the other three keep their reprojected history, kept within what the
   march holds round the block (its 3x3 texels), and take the block's sample where
   they have none. Over four frames each pixel is marched through its own ray: the
   detail at this pass's resolution, for the march's cost.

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
    vec4 sparse;   // xy the pixel of each 2x2 marched this frame (0 or 1 each), z 1 marching sparsely
};

#group 3
uniform sampler2D texCurrent; // light/fog_detail: outColor
uniform sampler2D texDist;    // light/fog_detail: outDist
uniform sampler2D texHistory; // this pass's result the frame before

void main() {
  ivec2 size = textureSize(texCurrent, 0);
  bool sparseMarch = sparse.z > 0.0;
  ivec2 outPx = ivec2(gl_FragCoord.xy);
  ivec2 px = clamp(sparseMarch ? outPx / 2 : outPx, ivec2(0), size - 1);
  bool marched = !sparseMarch || all(equal(outPx % ivec2(2), ivec2(sparse.xy)));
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

  // Kept within what this frame holds round the pixel (sparsely: round its block). Their mean
  // too, of those about as far away: what lies before or behind it has no part in it
  vec4 lo = current, hi = current;
  vec4 sum = vec4(0.0);
  float weights = 0.0;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      ivec2 near = clamp(px + ivec2(x, y), ivec2(0), size - 1);
      vec4 n = texelFetch(texCurrent, near, 0);
      lo = min(lo, n);
      hi = max(hi, n);
      float w = abs(texelFetch(texDist, near, 0).x - t) < 0.3 * t ? float((2 - abs(x)) * (2 - abs(y))) : 0.0;
      sum += w * n;
      weights += w;
    }
  }
  history = clamp(history, lo, hi);
  // Less of it where the view moved this pixel's detail across the screen: a pixel's move
  // keeps it all, a few pixels' keep half (moving, the frames before smear what is new)
  float moving = smoothstep(0.75, 4.0, length((at - uv) * vec2(textureSize(texHistory, 0))));
  // Too few frames are left then to average the march's grain: its neighbours do
  if (weights > 0.0) current = mix(current, sum / weights, moving);
  float keep = eyeMove.w * mix(1.0, 0.5, moving);
  outColor = marched ? mix(current, history, keep) : history;
}
