#ifndef include_planet_sun_shadow
#define include_planet_sun_shadow

/* -- The star's shadow on a planet's ground, read from the shadow map --------------------------------
   The opaque pass draws before the frame's map is made, so this reads the last frame's
   (RenderCoreSystem:starShadows), its frame given by `terrainShadowFrame` (`PlanetTerrain`), the eye's move
   since then included.
----------------------------------------------------------------------------- */

#include star_shadow

#group 3
uniform sampler2D terrainShadow;       // light/shadow_depth: the casters' depth along the light
uniform sampler2D terrainShadowFrame;  // its frame, a texel each (RGBA32F):
                                       //   0 R, w the cascades (0: none); 1 U, w texels a cascade's side;
                                       //   2 F; 3 the eye's move since (world units);
                                       //   4.. the cascades: x, y their centre along R, U, z half, w texel

vec4 shadowFrame(int i) {
  return texelFetch(terrainShadowFrame, ivec2(i, 0), 0);
}

// How much of the star's light reaches the camera-relative `p` (normal `N`): the cascade that holds it
// (the near one first), a bilinear depth test round its texel, `p` pushed off the ground along `N` and
// the test given some slack against the ground's own shadow.
float planetSunShadow(vec3 p, vec3 N, vec3 L) {
  vec4 r = shadowFrame(0), u = shadowFrame(1), f = shadowFrame(2);
  int count = int(r.w);
  if (count <= 0) return 1.0;
  float size = u.w;
  p += shadowFrame(3).xyz;
  float slope = 1.0 - abs(dot(N, L));
  for (int c = 0; c < 3; c++) {
    if (c >= count) break;
    vec4 cas = shadowFrame(4 + c);
    float texel = cas.w;
    vec3 q = p + N * (texel * (0.75 + 1.5 * slope));
    vec3 ls = shadowLightSpace(q, r.xyz, u.xyz, f.xyz);
    vec2 xy = (ls.xy - cas.xy) / cas.z;
    float edge = max(abs(xy.x), abs(xy.y));
    if (edge >= 0.97) continue;
    vec2 tc = vec2(xy.x * 0.5 + 0.5, 0.5 + xy.y * 0.5) * size - 0.5;
    vec2 base = floor(tc);
    vec2 w = tc - base;
    float bias = texel * (1.0 + 3.0 * slope);
    vec4 lit;
    for (int k = 0; k < 4; k++) {
      ivec2 t = ivec2(clamp(base + vec2(k & 1, k >> 1), vec2(0.0), vec2(size - 1.0)));
      t.x += c * int(size);
      lit[k] = ls.z - bias <= texelFetch(terrainShadow, t, 0).x ? 1.0 : 0.0;
    }
    float vis = mix(mix(lit.x, lit.y, w.x), mix(lit.z, lit.w, w.x), w.y);
    if (c == count - 1) vis = mix(vis, 1.0, smoothstep(0.85, 0.97, edge));
    return vis;
  }
  return 1.0;
}

#endif
