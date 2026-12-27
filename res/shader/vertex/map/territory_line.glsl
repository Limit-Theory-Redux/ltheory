#include common
#include map_params
#include map_line

/* The territories' borders (`Modules/Map/Render/Territory`), a line an instance (texels i*2: its ends'
   x and z in light years from the galaxy's centre; its colour). On the floor a line as wide in pixels at
   every zoom (`fragment/map/line`); with `mapShape.w` a soft band a few texels wide, top-down into the
   texture the volumes raise their walls from (`fragment/map/territory_wall`). */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

#group 2
uniform sampler2D borders;

const float WIDTH = 2.2;
// The band's half width in the volumes' texture, texels of its 2048.
const float WALL_TEXELS = 2.5;

void main() {
  int i = int(instanceIndex) * 2;
  vec4 ends = texelFetch(borders, mapTexel(i), 0);
  vec3 color = texelFetch(borders, mapTexel(i + 1), 0).rgb;
  float t = vertex_uv.x;
  float side = vertex_uv.y * 2.0 - 1.0;
  if (mapShape.w > 0.5) {
    vec2 d = ends.zw - ends.xy;
    float len = length(d);
    vec2 dir = len > 0.0 ? d / len : vec2(1.0, 0.0);
    float wide = WALL_TEXELS * 2.0 * mapScale.w / 2048.0;
    // Run a little past both ends, so the bands close at the corners.
    vec2 xz = mix(ends.xy, ends.zw, t) + vec2(-dir.y, dir.x) * side * wide + dir * (t * 2.0 - 1.0) * wide * 0.5;
    vLine = vec2(side, 0.0);
    vColor = vec4(color, 1.0);
    vStyle = vec4(0.0);
    vMeta = vec2(0.0);
    gl_Position = vec4(xz.x / mapScale.w, -xz.y / mapScale.w, 0.5, 1.0);
    return;
  }
  vec3 va = (mapView * vec4(mapCenter.xyz + vec3(ends.x, 0.0, ends.y), 1.0)).xyz;
  vec3 vb = (mapView * vec4(mapCenter.xyz + vec3(ends.z, 0.0, ends.w), 1.0)).xyz;
  vec4 position;
  mapLineVertex(va, vb, t, side, WIDTH, 0.0, 0.0, position);
  gl_Position = position;
  float depth = exp(-max(length(mix(va, vb, t)) - mapScale.x, 0.0) / (mapScale.x * 3.0));
  vColor = vec4(color, 0.7 * mapGrid.z * (0.45 + 0.55 * depth));
  vStyle = vec4(WIDTH, 0.0, 0.0, 0.0);
}
