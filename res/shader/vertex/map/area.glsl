#include common
#include map_params

/* The zones of a mode's areas (`Modules/Map/Render/MapRenderer`, `MapMode` areas): closed bodies in the
   star system, each a stretch of a band (a tube with an elliptic section, bent round the area's origin) or
   an ellipsoid. A grid is bent onto them: `vertex_uv.x` along the band (or from pole to pole), `vertex_uv.y`
   round its section. One draw an area, which has its origin in `mapOrigin`, its scale (map units a game
   unit) in `mapScale.z`, its first zone in `mapCounts.x` and the key in front in `mapFade.z` (-1: all).
   Data (five texels a zone, game units and radians):
     band: from, to, radius, 0           | half width, half height, tilt about +x, unused
     ellipsoid: middle, 1                | half sizes, unused
     both: colour, key                   | fill at its start, at its end, edge, softness
           a line at its start, at its end (0, 1), rounding, unused */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

out vec3 vPlace;
out vec3 vNormal;
out float vAlong;
out float vFill;
flat out vec3 vColor;
flat out vec4 vLook;
flat out float vRound;

#group 2
uniform sampler2D areaData;

const float AREA_TURN = 6.28318531;
/* A zone's body is never thinner on screen than this, pixels to its edge. */
const float AREA_MIN_PX = 2.5;
/* Seen flat (2D) a body keeps this much of its height, so that it still has an outline. */
const float AREA_FLAT = 0.2;

void main() {
  int b = (int(mapCounts.x) + int(instanceIndex)) * 5;
  vec4 a = texelFetch(areaData, mapTexel(b), 0);
  vec4 size = texelFetch(areaData, mapTexel(b + 1), 0);
  vec4 color = texelFetch(areaData, mapTexel(b + 2), 0);
  vec4 look = texelFetch(areaData, mapTexel(b + 3), 0);
  vec4 ends = texelFetch(areaData, mapTexel(b + 4), 0);
  float scale = mapScale.z;
  float flatten = mapShape.x;
  float high = max(flatten, AREA_FLAT);
  float turn = vertex_uv.y * AREA_TURN;
  vec3 middle;
  vec3 offset;
  vec3 normal;
  if (a.w < 0.5) {
    float at = mix(a.x, a.y, vertex_uv.x);
    float s = sin(size.z);
    float c = cos(size.z);
    vec3 outward = vec3(cos(at), -sin(at) * s, sin(at) * c);
    vec3 up = vec3(0.0, c, s);
    middle = outward * a.z * scale * vec3(1.0, flatten, 1.0) + mapOrigin.xyz;
    float px = 2.0 * length(middle) / (mapProj[1][1] * mapScreen.y);
    vec2 halfSize = max(size.xy * scale, vec2(AREA_MIN_PX, 0.5 * AREA_MIN_PX) * px);
    offset = outward * cos(turn) * halfSize.x + up * sin(turn) * halfSize.y;
    normal = outward * cos(turn) / halfSize.x + up * sin(turn) / halfSize.y;
  } else {
    float polar = vertex_uv.x * 0.5 * AREA_TURN;
    vec3 u = vec3(sin(polar) * cos(turn), cos(polar), sin(polar) * sin(turn));
    middle = a.xyz * scale * vec3(1.0, flatten, 1.0) + mapOrigin.xyz;
    vec3 halfSize = size.xyz * scale;
    offset = u * halfSize;
    normal = u / halfSize;
  }
  offset.y *= high;
  normal.y /= high;
  vec3 p = middle + offset;
  gl_Position = mapClip((mapView * vec4(p, 1.0)).xyz);
  vPlace = p / scale;
  vNormal = normalize(normal);
  vAlong = vertex_uv.x;
  bool front = mapFade.z < -0.5 || abs(color.w - mapFade.z) < 0.5;
  float strength = mapFade.y * (front ? 1.0 : 0.12);
  vFill = mix(look.x, look.y, vertex_uv.x) * strength;
  vColor = color.rgb;
  vLook = vec4(look.z * strength, look.w, ends.xy);
  vRound = ends.z;
}
