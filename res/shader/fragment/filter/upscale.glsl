#include fragment
#include noise
#include screen_fit

/* -- The finished picture at the window's size, from one drawn smaller ----------------------------------
   Twelve texels round the pixel through a cubic that is turned and stretched along the edge that runs there, so
   slanted edges come out as lines and not as stairs; on even ground, and where edges cross, it is the plain round
   cubic. After the idea of AMD's edge adaptive upsampling. The result stays within its four nearest texels, so
   nothing rings. For a picture as shown (tone mapped): in linear light a bright edge would outweigh the rest.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
  vec2 size;     // the source's, pixels
  float stretch; // how much longer than wide the filter gets along a clean edge (0: always round)
  vec2 fit;      // the screen's (include/screen_fit)
};
#group 3
uniform sampler2D src;

float lumaOf(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

vec3 at(ivec2 p) { return texelFetch(src, clamp(p, ivec2(0), ivec2(size) - 1), 0).rgb; }

// Catmull-Rom's weight at a distance
float cubic(float r) {
  if (r >= 2.0) return 0.0;
  return r < 1.0 ? (1.5 * r - 2.5) * r * r + 1.0 : ((-0.5 * r + 2.5) * r - 4.0) * r + 2.0;
}

// How much the brightness changes across a texel, from those before and after it: .x with its sign, .y how
// clean an edge it is (1: a steady rise, 0: a line or a dot)
vec2 rise(float before, float mid, float after) {
  float d = after - before;
  float most = max(abs(mid - before), abs(after - mid));
  float clean = most > 1e-5 ? min(abs(d) / most, 1.0) : 0.0;
  return vec2(d, clean * clean);
}

void main() {
  vec2 p = uv * size - 0.5;
  ivec2 b = ivec2(floor(p));
  vec2 f = p - vec2(b);

  // Rows from below: 1 to 2 across the bottom, 0 to 3 across the two middle ones, 1 to 2 across the top
  vec3 c10 = at(b + ivec2(0, -1)), c20 = at(b + ivec2(1, -1));
  vec3 c01 = at(b + ivec2(-1, 0)), c11 = at(b), c21 = at(b + ivec2(1, 0)), c31 = at(b + ivec2(2, 0));
  vec3 c02 = at(b + ivec2(-1, 1)), c12 = at(b + ivec2(0, 1)), c22 = at(b + ivec2(1, 1)), c32 = at(b + ivec2(2, 1));
  vec3 c13 = at(b + ivec2(0, 2)), c23 = at(b + ivec2(1, 2));
  float l10 = lumaOf(c10), l20 = lumaOf(c20), l01 = lumaOf(c01), l11 = lumaOf(c11), l21 = lumaOf(c21),
    l31 = lumaOf(c31), l02 = lumaOf(c02), l12 = lumaOf(c12), l22 = lumaOf(c22), l32 = lumaOf(c32),
    l13 = lumaOf(c13), l23 = lumaOf(c23);

  // The slope at the four nearest texels, each by its share of the pixel
  vec4 share = vec4((1.0 - f.x) * (1.0 - f.y), f.x * (1.0 - f.y), (1.0 - f.x) * f.y, f.x * f.y);
  vec2 x = share.x * rise(l01, l11, l21) + share.y * rise(l11, l21, l31) + share.z * rise(l02, l12, l22)
    + share.w * rise(l12, l22, l32);
  vec2 y = share.x * rise(l10, l11, l12) + share.y * rise(l20, l21, l22) + share.z * rise(l11, l12, l13)
    + share.w * rise(l21, l22, l23);
  vec2 slope = vec2(x.x, y.x);
  float steep = length(slope);
  vec2 across = steep > 1.0 / 128.0 ? slope / steep : vec2(1.0, 0.0);
  float edge = steep > 1.0 / 128.0 ? clamp(0.5 * (x.y + y.y), 0.0, 1.0) : 0.0;
  // The twelve texels reach further along a slanted edge than along an upright one.
  float longer = 1.0 / (1.0 + stretch * edge);

  vec3 sum = vec3(0.0);
  float weight = 0.0;
  #define TAP(c, ox, oy) { \
    vec2 d = vec2(ox, oy) - f; \
    float w = cubic(length(vec2(dot(d, across), (d.y * across.x - d.x * across.y) * longer))); \
    sum += w * (c); weight += w; }
  TAP(c10, 0.0, -1.0) TAP(c20, 1.0, -1.0)
  TAP(c01, -1.0, 0.0) TAP(c11, 0.0, 0.0) TAP(c21, 1.0, 0.0) TAP(c31, 2.0, 0.0)
  TAP(c02, -1.0, 1.0) TAP(c12, 0.0, 1.0) TAP(c22, 1.0, 1.0) TAP(c32, 2.0, 1.0)
  TAP(c13, 0.0, 2.0) TAP(c23, 1.0, 2.0)
  vec3 least = min(min(c11, c21), min(c12, c22)), most = max(max(c11, c21), max(c12, c22));
  vec3 c = clamp(sum / max(weight, 1e-4), least, most);
  // The picture's own dither was smoothed away with the scaling.
  outColor = vec4(c + (noise(gl_FragCoord.xy) - 0.5) / 255.0, 1.0);
  if (fit != vec2(0.0)) outColor.rgb = screenFit(outColor.rgb, fit);
}
