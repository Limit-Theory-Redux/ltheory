#include common
#include map_params

/* The puffs of a mode's areas (`Modules/Map/Render/MapRenderer`, `MapMode` areas): soft clouds that
   together fill a volume in the star system, a belt or a field of rocks. One draw an area, which has
   its place in `mapOrigin`, its scale (map units a game unit) in `mapScale.z`, its first puff in
   `mapCounts.x` and the key in front in `mapFade.z` (-1: all; the others step back).
   Data (three texels a puff):
     place from the area's origin, radius (game units) | colour, strength | key, detail, seed, smallest px */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

out vec2 vQuad;
flat out vec4 vColor;
flat out vec2 vLook;

#group 2
uniform sampler2D areaData;

void main() {
  int b = (int(mapCounts.x) + int(instanceIndex)) * 3;
  vec4 place = texelFetch(areaData, mapTexel(b), 0);
  vec4 color = texelFetch(areaData, mapTexel(b + 1), 0);
  vec4 look = texelFetch(areaData, mapTexel(b + 2), 0);
  // The heights flatten in 2D, as the bodies' do.
  vec3 p = place.xyz * mapScale.z * vec3(1.0, mapShape.x, 1.0) + mapOrigin.xyz;
  vec3 v = (mapView * vec4(p, 1.0)).xyz;
  float dist = -v.z;
  float perPx = 2.0 * dist / (mapProj[1][1] * mapScreen.y);
  float radius = max(place.w * mapScale.z, look.w * perPx);
  if (dist <= radius * 0.2) {
    gl_Position = MAP_CULLED;
    return;
  }
  vec2 corner = vertex_uv * 2.0 - 1.0;
  v.xy += corner * radius;
  gl_Position = mapClip(v);
  vQuad = corner;
  // Fades out as the eye comes into it, rather than filling the screen.
  float inside = smoothstep(radius * 0.2, radius * 1.5, dist);
  float front = (mapFade.z < -0.5 || abs(look.x - mapFade.z) < 0.5) ? 1.0 : 0.07;
  vColor = vec4(color.rgb, color.a * mapFade.y * inside * front);
  // A small puff has no room for its breaks: they would only sparkle.
  vLook = vec2(look.y * smoothstep(8.0, 40.0, radius / perPx), look.z);
}
