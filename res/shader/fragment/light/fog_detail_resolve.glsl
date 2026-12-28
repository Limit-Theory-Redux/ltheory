#include fragment
#include space_fog

/* -- The detail, over time ----------------------------------------------------------
   light/fog_detail marches each pixel at another depth along its steps each
   frame, so one frame's detail is grainy. This pass blends it with the frames
   before: the previous result where it saw the same point (reprojected at the
   distance the detail lies at, with the previous frame's view), kept within what
   this frame holds round the pixel (its 3x3 neighbourhood), so a still view
   converges to a smooth one and a moving one doesn't smear; where the view moved
   the detail by more than a pixel, less of the history is kept, and the frame's
   samples round the pixel stand in for it.

   Only the march's texels as deep as the pixel count as round it. The detail of the
   backdrop and that of a surface are other terms (light/fog_detail), and a turning view
   uncovers sky where a hull was: what the hull left in the history there would show as a
   bright rim round it that fades once the view is still. So the history holds the depth
   it was seen at too, and what it holds of another depth than the pixel's is left out.

   Marched sparsely (`sparse.z`), light/fog_detail covers each 2x2 of this pass's
   pixels with one of its own, marched through one of the four (`sparse.xy`), a
   different one each frame. That one blends the new sample with its history as
   above; the other three keep their reprojected history, kept within what the
   march holds round the block (its 3x3 texels), and take the block's sample where
   they have none. Over four frames each pixel is marched through its own ray: the
   detail at this pass's resolution, for the march's cost.

   outColor: light/fog_detail's outColor, accumulated
   outDepth: r the depth of the pixel it is for
----------------------------------------------------------------------------- */

layout(location = 1) out vec4 outDepth;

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
uniform sampler2D texDepth;   // linear depth
uniform sampler2D texHistoryDepth; // outDepth the frame before

// Whether two depths are of the same thing, about
bool alike(float a, float b) { return abs(a - b) <= 0.1 * min(a, b); }

// The history at `at`, of its texels as deep as `d`; false where it holds none, or one that isn't a
// number (NaN fails x == x): blended in, that would stay forever
bool historyAt(vec2 at, float d, out vec4 history) {
  ivec2 size = textureSize(texHistory, 0);
  vec2 g = at * vec2(size) - 0.5;
  ivec2 c0 = ivec2(floor(g));
  vec2 f = g - vec2(c0);
  float weights = 0.0;
  history = vec4(0.0);
  for (int y = 0; y < 2; y++) {
    for (int x = 0; x < 2; x++) {
      ivec2 c = clamp(c0 + ivec2(x, y), ivec2(0), size - 1);
      if (!alike(texelFetch(texHistoryDepth, c, 0).x, d)) continue;
      float w = (x == 0 ? 1.0 - f.x : f.x) * (y == 0 ? 1.0 - f.y : f.y);
      history += w * texelFetch(texHistory, c, 0);
      weights += w;
    }
  }
  if (weights < 0.05) return false;
  history /= weights;
  return all(equal(history, history));
}

// The depth march texel `at` saw, through the pixel of its 2x2 it marched
float marchedDepth(ivec2 at, ivec2 size, ivec2 dsize) {
  vec2 off = sparse.z > 0.0 ? (sparse.xy - 0.5) * 0.5 : vec2(0.0);
  return fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(at) + 0.5 + off) / vec2(size), dsize), 0).x);
}

void main() {
  ivec2 size = textureSize(texCurrent, 0);
  bool sparseMarch = sparse.z > 0.0;
  ivec2 outPx = ivec2(gl_FragCoord.xy);
  ivec2 px = clamp(sparseMarch ? outPx / 2 : outPx, ivec2(0), size - 1);
  bool marched = !sparseMarch || all(equal(outPx % ivec2(2), ivec2(sparse.xy)));
  vec4 current = texelFetch(texCurrent, px, 0);
  float t = texelFetch(texDist, px, 0).x;

  // What this frame holds round the pixel (sparsely: round its block), of the texels as deep as
  // it. Their mean too, and that of those whose detail is about as far away: what lies before or
  // behind it has no part in it
  ivec2 dsize = textureSize(texDepth, 0);
  float dc = fogDepthOf(texelFetch(texDepth, fogDepthPixel(uv, dsize), 0).x);
  outDepth = vec4(dc, 0.0, 0.0, 0.0);
  // The block's sample is of another depth than this pixel: where the detail lies from one as deep
  bool own = alike(marchedDepth(px, size, dsize), dc);
  for (int i = 0; i < 9 && !own; i++) {
    ivec2 near = clamp(px + ivec2(i % 3, i / 3) - 1, ivec2(0), size - 1);
    if (!alike(marchedDepth(near, size, dsize), dc)) continue;
    t = texelFetch(texDist, near, 0).x;
    break;
  }
  vec4 lo = vec4(1e30), hi = vec4(-1e30);
  vec4 sum = vec4(0.0), sumNear = vec4(0.0);
  float weights = 0.0, weightsNear = 0.0;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      ivec2 near = clamp(px + ivec2(x, y), ivec2(0), size - 1);
      if (!alike(marchedDepth(near, size, dsize), dc)) continue;
      vec4 n = texelFetch(texCurrent, near, 0);
      lo = min(lo, n);
      hi = max(hi, n);
      float w = float((2 - abs(x)) * (2 - abs(y)));
      sum += w * n;
      weights += w;
      if (abs(texelFetch(texDist, near, 0).x - t) < 0.3 * t) {
        sumNear += w * n;
        weightsNear += w;
      }
    }
  }
  if (weights <= 0.0) {
    lo = current;
    hi = current;
  } else if (!own) {
    current = sum / weights;
  }
  outColor = current;
  if (eyeMove.w <= 0.0) return;
  // Without a history the march's grain is averaged over the pixel's neighbours alone
  if (weightsNear > 0.0) outColor = sumNear / weightsNear;

  // Where this pixel's detail was the frame before
  vec4 q = vec4(normalize(worldDir) * t + eyeMove.xyz, 1.0);
  vec4 clip = vec4(dot(prevViewProj[0], q), dot(prevViewProj[1], q), dot(prevViewProj[2], q), dot(prevViewProj[3], q));
  if (clip.w <= 0.0) return;
  vec2 at = clip.xy / clip.w * 0.5 + 0.5;
  if (any(lessThan(at, vec2(0.0))) || any(greaterThan(at, vec2(1.0)))) return;
  vec4 history;
  if (!historyAt(at, dc, history)) return;
  history = clamp(history, lo, hi);
  // Less of it where the view moved this pixel's detail across the screen: a pixel's move
  // keeps it all, a few pixels' keep half (moving, the frames before smear what is new)
  float moving = smoothstep(0.75, 4.0, length((at - uv) * vec2(textureSize(texHistory, 0))));
  // Too few frames are left then to average the march's grain: its neighbours do
  if (own && weightsNear > 0.0) current = mix(current, sumNear / weightsNear, moving);
  float keep = eyeMove.w * mix(1.0, 0.5, moving);
  outColor = marched ? mix(current, history, keep) : history;
}
