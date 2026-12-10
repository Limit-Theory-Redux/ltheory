#include common
#include map_params

/* The galaxy's haze (`Modules/Map/Render/MapRenderer`): a wide, soft glow round every system with a
   haze in its style, sized in world units (`mapScale.z`), so a mode's territories, wealth or danger
   read as clouds that grow with the zoom. Data as `vertex/map/point`. */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

out vec2 vQuad;
flat out vec4 vColor;

#group 2
uniform sampler2D styleOld;
uniform sampler2D styleNew;

void main() {
  int b = int(instanceIndex) * 4;
  float k = mapFade.x;
  vec4 geo = texelFetch(styleNew, mapTexel(b), 0);
  vec4 color = mix(texelFetch(styleOld, mapTexel(b + 1), 0), texelFetch(styleNew, mapTexel(b + 1), 0), k);
  vec4 misc = mix(texelFetch(styleOld, mapTexel(b + 3), 0), texelFetch(styleNew, mapTexel(b + 3), 0), k);
  float haze = misc.y;
  vec3 v = (mapView * vec4(mapShaped(geo.xyz) + mapOrigin.xyz, 1.0)).xyz;
  float dist = -v.z;
  float radius = mapScale.z * (0.55 + 0.45 * min(haze, 2.0));
  if (haze <= 0.001 || dist <= radius * 0.2) {
    gl_Position = MAP_CULLED;
    return;
  }
  vec2 corner = vertex_uv * 2.0 - 1.0;
  v.xy += corner * radius;
  gl_Position = mapClip(v);
  vQuad = corner;
  // Fades out as the eye comes into it, rather than filling the screen.
  float inside = smoothstep(radius * 0.2, radius * 1.2, dist);
  vColor = vec4(color.rgb, min(haze, 1.5) * mapFade.y * mapDepthFade(dist, 0.25) * inside * mapCounts.w);
}
