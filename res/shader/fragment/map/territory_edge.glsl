#include common

/* The territory's edges (`Modules/Map/Render/MapRenderer`, over `vertex/fullscreen_ndc`), once a style
   change: from the claims texture (`vertex/map/claim`: colour, how far inside its claim) to the one the
   floor and the volumes read: the colour of the territory (on a border, the brighter side's), and in
   alpha how much a line runs there: where two territories meet, or where one runs out. */

in vec2 uv;

layout(location = 0) out vec4 outColor;

#group 3
uniform sampler2D claims;

float lum(vec3 c) {
  return max(c.r, max(c.g, c.b));
}

void main() {
  ivec2 size = textureSize(claims, 0);
  // The texel this fragment writes: the same row in both textures (uv runs bottom-up, texels top-down).
  ivec2 p = ivec2(gl_FragCoord.xy);
  vec4 c = texelFetch(claims, p, 0);
  vec3 side = c.rgb;
  float border = 0.0;
  for (int dy = -2; dy <= 2; dy++) {
    for (int dx = -2; dx <= 2; dx++) {
      if (dx * dx + dy * dy > 5) continue;
      ivec2 q = clamp(p + ivec2(dx, dy), ivec2(0), size - 1);
      vec3 n = texelFetch(claims, q, 0).rgb;
      float d = length(n - c.rgb);
      if (d > 0.04) {
        border = max(border, 1.0 - 0.18 * float(dx * dx + dy * dy));
        if (lum(n) > lum(side)) side = n;
      }
    }
  }
  float owned = step(0.02, lum(c.rgb));
  // Where the claim runs out: the outer rim of a territory.
  float rim = owned * (1.0 - smoothstep(0.015, 0.06, c.a));
  outColor = vec4(side, max(border, rim));
}
