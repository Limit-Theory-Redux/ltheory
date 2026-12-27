#include common
#include map_params
#include map_line

/* The galaxy's links and stalks (`Modules/Map/Render/MapRenderer`), a unit quad each, instanced by
   index. Below `mapCounts.y` an index is a link (texels at `mapCounts.z` + j*4: its two systems,
   1 on the planned route and how much it takes its ends' colours; colour; width, flow, dash, pulse);
   from there on a system's stalk down to the galactic plane (`mapScale.y`). `mapFade.w` is how far the
   view has changed to the system's: the links fade out with it, but for the route's. */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

#group 2
uniform sampler2D styleOld;
uniform sampler2D styleNew;

vec4 styleAt(int texel) {
  return mix(texelFetch(styleOld, mapTexel(texel), 0), texelFetch(styleNew, mapTexel(texel), 0), mapFade.x);
}

void main() {
  int j = int(instanceIndex);
  int links = int(mapCounts.y);
  float t = vertex_uv.x;
  float side = vertex_uv.y * 2.0 - 1.0;
  vec3 pa;
  vec3 pb;
  vec4 color;
  vec4 style;
  if (j < links) {
    int b = int(mapCounts.z) + j * 4;
    vec4 ends = texelFetch(styleNew, mapTexel(b), 0);
    int ia = int(ends.x) * 4;
    int ib = int(ends.y) * 4;
    pa = mapShaped(texelFetch(styleNew, mapTexel(ia), 0).xyz);
    pb = mapShaped(texelFetch(styleNew, mapTexel(ib), 0).xyz);
    vec4 own = styleAt(b + 1);
    vec4 endColor = styleAt((t < 0.5 ? ia : ib) + 1);
    color = vec4(mix(own.rgb, endColor.rgb, ends.w), own.a);
    style = styleAt(b + 2);
    if (ends.z < 0.5) color.a *= 1.0 - mapFade.w;
  } else {
    int s = (j - links) * 4;
    pa = mapShaped(texelFetch(styleNew, mapTexel(s), 0).xyz);
    pb = vec3(pa.x, mapScale.y, pa.z);
    vec4 sc = styleAt(s + 1);
    color = vec4(mix(sc.rgb, vec3(0.45, 0.65, 0.9), 0.55), mapGrid.w * (t < 0.5 ? 1.0 : 0.35));
    style = vec4(1.0, 0.0, 0.0, 0.0);
    if (abs(pa.y - mapScale.y) < mapScale.x * 1e-3 || color.a <= 0.0) {
      gl_Position = MAP_CULLED;
      return;
    }
  }
  if (color.a <= 0.0 || style.x <= 0.0) {
    gl_Position = MAP_CULLED;
    return;
  }
  vec3 va = (mapView * vec4(pa + mapOrigin.xyz, 1.0)).xyz;
  vec3 vb = (mapView * vec4(pb + mapOrigin.xyz, 1.0)).xyz;
  vec4 position;
  mapLineVertex(va, vb, t, side, style.x, 0.0, 1.0, position);
  gl_Position = position;
  float dist = -(t < 0.5 ? va.z : vb.z);
  vColor = vec4(color.rgb, color.a * mapFade.y * mapDepthFade(max(dist, 0.0), 0.25));
  vStyle = style;
}
