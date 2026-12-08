#include common
#include map_params
#include map_line

/* Drop lines of the map's star system (`Modules/Map/Render/MapRenderer`): from each body, station and
   ship down to the system's plane (`mapScale.y`, relative to the eye), so its height above or below
   the plane reads at a glance. Instanced by body; data as `vertex/map/body`. Stars have none. */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

#group 2
uniform sampler2D bodyData;

void main() {
  int b = int(instanceIndex) * 4;
  vec4 pr = texelFetch(bodyData, mapTexel(b), 0);
  vec4 color = texelFetch(bodyData, mapTexel(b + 1), 0);
  vec4 kind = texelFetch(bodyData, mapTexel(b + 2), 0);
  if (kind.x < 0.5 || kind.x > 6.5 || color.a <= 0.01) {
    gl_Position = MAP_CULLED;
    return;
  }
  vec3 pa = pr.xyz;
  vec3 pb = vec3(pr.x, mapScale.y, pr.z);
  vec3 va = (mapView * vec4(pa, 1.0)).xyz;
  vec3 vb = (mapView * vec4(pb, 1.0)).xyz;
  vec4 position;
  mapLineVertex(va, vb, vertex_uv.x, vertex_uv.y * 2.0 - 1.0, 1.0, 0.0, 1.0, position);
  gl_Position = position;
  // A drop line longer than a few hundred pixels (its plane far off, deep in a zoom) fades out
  // along its length instead of crossing the screen.
  vec4 ca = mapProj * vec4(va, 1.0);
  vec4 cb = mapProj * vec4(vb, 1.0);
  float lenPx = (ca.w > 0.0 && cb.w > 0.0) ? length((ca.xy / ca.w - cb.xy / cb.w) * 0.5 * mapScreen.xy) : 1e4;
  float reach = clamp(260.0 / max(lenPx, 1.0), 0.0, 1.0);
  // Brighter at the body, fading towards the plane.
  vColor = vec4(mix(color.rgb, vec3(0.45, 0.7, 1.0), 0.6), min(color.a, 1.0) * mapFade.y * mapGrid.w * (vertex_uv.x < 0.5 ? 0.55 * (0.4 + 0.6 * reach) : 0.2 * reach));
  vStyle = vec4(0.8, 0.0, 0.0, 0.0);
}
