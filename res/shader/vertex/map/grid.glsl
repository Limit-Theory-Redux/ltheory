#include common
#include map_params

/* The map's plane grid (`Modules/Map/Render/MapRenderer`): one quad in the plane, centred on the
   grid's centre (`mapCenter`), `mapScale.w` across each way. */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;

out vec2 vPlane;
out vec3 vView;

void main() {
  vec2 corner = vertex_uv * 2.0 - 1.0;
  vec2 plane = corner * mapScale.w;
  vec3 world = mapCenter.xyz + vec3(plane.x, 0.0, plane.y);
  vec3 v = (mapView * vec4(world, 1.0)).xyz;
  vPlane = plane;
  vView = v;
  gl_Position = mapClip(v);
}
