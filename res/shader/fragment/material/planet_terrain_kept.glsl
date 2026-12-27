/* -- A planet's terrain, over the frames ------------------------------------------------
   material/planet_terrain shades one pixel of every two by two a frame, each of the four in turn. This makes the whole
   picture of the ground of them: the pixel shaded this frame as it is, and the other three as they showed the same
   place in the frames before, found by its distance and the last frame's view. A still view shows after four frames
   what shading every pixel would. A pixel whose place was not in the last picture (it lay behind a hill, or outside the
   view) takes the mean of this frame's round it, at about its distance, until its own turn within three frames (seven
   from afar, where only every other square of the quarter's pixels is shaded a frame). While the view moves, a pixel
   kept stays within the light of those shaded round it: its own is a few frames old, and would show as lines between
   them where the light changes with the view.

   outColor: its light, and the root of its distance (0: no ground); outMore: its normal (`encodeNormal`), how white it
   is (include/ground_white, in 8 bits).
----------------------------------------------------------------------------- */

#include common
#include view_block
#include ground_white

in vec3 worldDir;
layout(location = 0) out vec4 outColor;
layout(location = 1) out vec4 outMore;

#group 2
layout(std140) uniform Params {
  vec4 prevViewProj[4];  // the last picture's view-projection (rows, relative to its eye)
  vec4 eyeMove;          // xyz from a place relative to the eye to the same relative to the last's; w 1 with a last picture
  vec4 turn;             // xy the pixel of every two by two shaded this frame; z, w the ground's first and past its last patch
  vec4 squares;          // x which squares of two by two of those are shaded, as on a chessboard: 1 or 2; 0 all
};

#group 3
uniform sampler2D terrainSeen;   // material/planet_terrain_seen's
uniform sampler2D shaded;        // material/planet_terrain's: its light, w 1 where there is ground
uniform sampler2D shadedNormal;  // its normal, how white it is (`setNormal`, `setGroundWhite`)
uniform sampler2D lastColor;     // this pass's the frame before
uniform sampler2D lastMore;

// Where the shaded pixel `t` (of every two by two) lies in the pictures of them: from afar only every other square of
// them is shaded, side by side (include/planet_terrain_shade). Below 0 for one that is not.
ivec2 shadedPlace(ivec2 t) {
  if (squares.x < 0.5) return t;
  ivec2 square = t / 2;
  if (((square.x + square.y) & 1) != int(squares.x + 0.5) - 1) return ivec2(-1);
  return ivec2(2 * (square.x / 2) + (t.x & 1), t.y);
}

vec4 shadedAt(ivec2 t) {
  ivec2 at = shadedPlace(t);
  return at.x < 0 ? vec4(0.0) : texelFetch(shaded, at, 0);
}

vec4 shadedNormalAt(ivec2 t) {
  return texelFetch(shadedNormal, max(shadedPlace(t), ivec2(0)), 0);
}

// A shaded pixel's normal and whiteness as `outMore` keeps them.
vec4 keptMore(vec4 shaded) {
  return vec4(shaded.xy, packGroundWhite(groundWhiteOfLane(shaded.z)), shaded.w);
}

// The last picture's light at `at` (texels), sharp: Catmull-Rom's curve through the four by four texels round it, kept
// within the nearest four, so nothing rings.
vec3 lastSharp(vec2 at, vec3 lo, vec3 hi) {
  vec2 base = floor(at - 0.5), f = at - 0.5 - base;
  vec2 w[4];
  w[0] = f * (-0.5 + f * (1.0 - 0.5 * f));
  w[1] = 1.0 + f * f * (-2.5 + 1.5 * f);
  w[2] = f * (0.5 + f * (2.0 - 1.5 * f));
  w[3] = f * f * (-0.5 + 0.5 * f);
  ivec2 last = textureSize(lastColor, 0) - 1;
  vec3 sum = vec3(0.0);
  for (int y = 0; y < 4; ++y) {
    for (int x = 0; x < 4; ++x) {
      sum += w[x].x * w[y].y * texelFetch(lastColor, clamp(ivec2(base) + ivec2(x, y) - 1, ivec2(0), last), 0).xyz;
    }
  }
  return clamp(sum, lo, hi);
}

// `light` within that of the three by three pixels shaded this frame round the texel `mid` of theirs.
vec3 amongShaded(vec3 light, ivec2 mid) {
  ivec2 last = textureSize(shaded, 0) - 1;
  vec3 lo = vec3(1e30), hi = vec3(-1e30);
  for (int y = -1; y <= 1; ++y) {
    for (int x = -1; x <= 1; ++x) {
      vec4 c = shadedAt(clamp(mid + ivec2(x, y), ivec2(0), last));
      if (c.w <= 0.0) continue;
      lo = min(lo, c.xyz);
      hi = max(hi, c.xyz);
    }
  }
  return lo.x <= hi.x ? clamp(light, lo, hi) : light;
}

void main() {
  ivec2 px = ivec2(gl_FragCoord.xy), half2 = px / 2;
  vec2 seen = texelFetch(terrainSeen, px, 0).xy;
  if (seen.x < 0.5 || floor(seen.x + 0.5) < turn.z || floor(seen.x + 0.5) >= turn.w) discard;
  float far = sqrt(seen.y);
  if (all(equal(px - 2 * half2, ivec2(turn.xy)))) {
    vec4 own = shadedAt(half2);
    if (own.w > 0.0) {
      outColor = vec4(own.xyz, far);
      outMore = keptMore(shadedNormalAt(half2));
      return;
    }
  }

  // How much the ground's distance changes from pixel to pixel here: most toward the horizon.
  float slant = 0.0;
  for (int k = 0; k < 4; ++k) {
    vec2 near = texelFetch(terrainSeen, px + ivec2(k == 0 ? 1 : k == 1 ? -1 : 0, k == 2 ? 1 : k == 3 ? -1 : 0), 0).xy;
    if (near.x > 0.5) slant = max(slant, abs(near.y - seen.y));
  }
  if (eyeMove.w > 0.5) {
    vec4 q = vec4(normalize(worldDir) * seen.y + eyeMove.xyz, 1.0);
    vec4 clip = vec4(dot(prevViewProj[0], q), dot(prevViewProj[1], q), dot(prevViewProj[2], q), dot(prevViewProj[3], q));
    vec2 size = vec2(textureSize(lastColor, 0)), at = (clip.xy / clip.w * 0.5 + 0.5) * size;
    if (clip.w > 0.0 && all(greaterThan(at, vec2(0.0))) && all(lessThan(at, size))) {
      // (A still view's own pixel, exactly.)
      vec2 own = vec2(px) + 0.5;
      bool still = all(lessThan(abs(at - own), vec2(0.01)));
      if (still) at = own;
      float then = length(q.xyz), loose = 0.01 * then + min(2.0 * slant, 0.25 * then);
      ivec2 base = ivec2(floor(at - 0.5)), last = ivec2(size) - 1;
      vec3 lo = vec3(1e30), hi = vec3(-1e30), nearest = vec3(0.0);
      float closest = 1e30;
      int found = 0;
      for (int k = 0; k < 4; ++k) {
        ivec2 t = clamp(base + ivec2(k & 1, k >> 1), ivec2(0), last);
        vec4 c = texelFetch(lastColor, t, 0);
        if (c.w <= 0.0 || abs(c.w * c.w - then) > loose || !all(equal(c, c))) continue;
        found++;
        lo = min(lo, c.xyz);
        hi = max(hi, c.xyz);
        vec2 off = vec2(t) + 0.5 - at;
        if (dot(off, off) < closest) { closest = dot(off, off); nearest = c.xyz; }
      }
      if (found > 0) {
        vec3 light = found == 4 ? lastSharp(at, lo, hi) : nearest;
        if (!still) light = amongShaded(light, half2);
        outColor = vec4(light, far);
        outMore = texelFetch(lastMore, clamp(ivec2(at), ivec2(0), last), 0);
        return;
      }
    }
  }

  // This frame's round it.
  vec3 sum = vec3(0.0), any0 = vec3(0.0);
  vec4 more = vec4(0.5, 0.5, packGroundWhite(0.0), 0.0);
  float weights = 0.0, most = 0.0;
  ivec2 size2 = textureSize(shaded, 0);
  for (int y = -1; y <= 1; ++y) {
    for (int x = -1; x <= 1; ++x) {
      ivec2 t = clamp(half2 + ivec2(x, y), ivec2(0), size2 - 1);
      vec4 c = shadedAt(t);
      if (c.w <= 0.0) continue;
      ivec2 from = 2 * t + ivec2(turn.xy);
      float d = texelFetch(terrainSeen, from, 0).y;
      vec2 off = vec2(from - px);
      float w = exp(-0.5 * dot(off, off)) * (abs(d - seen.y) < 0.01 * seen.y + 4.0 * slant ? 1.0 : 1e-3);
      sum += w * c.xyz;
      weights += w;
      if (w > most) { most = w; more = keptMore(shadedNormalAt(t)); }
    }
  }
  outColor = vec4(weights > 0.0 ? sum / weights : vec3(0.0), far);
  outMore = more;
}
