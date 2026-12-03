#include common
#include map_params

/* Stars, planets, moons, stations and ships of the map's star system (`Modules/Map/Render/MapRenderer`):
   a unit quad each, instanced by index, its data from the system's texture (texels i*4 .. i*4+3: the
   position relative to the eye and the radius; colour and intensity; kind, smallest size in pixels,
   seed, highlight; the direction to the star). A body is as large as it is on screen, but never
   smaller than its kind's smallest size. */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

out vec2 vQuad;
flat out vec4 vColor;
flat out vec4 vKind;
flat out vec3 vLight;
flat out vec4 vBasis;

#group 2
uniform sampler2D bodyData;

void main() {
  int b = int(instanceIndex) * 4;
  vec4 pr = texelFetch(bodyData, mapTexel(b), 0);
  vec4 color = texelFetch(bodyData, mapTexel(b + 1), 0);
  vec4 kind = texelFetch(bodyData, mapTexel(b + 2), 0);
  vec4 light = texelFetch(bodyData, mapTexel(b + 3), 0);
  vec3 v = (mapView * vec4(pr.xyz, 1.0)).xyz;
  float dist = -v.z;
  if (dist <= 0.0 || color.a <= 0.0) {
    gl_Position = MAP_CULLED;
    return;
  }
  float projected = pr.w * mapProj[1][1] * 0.5 * mapScreen.y / dist;
  float px = max(projected, kind.y);
  // How far past the body the quad reaches: a star's corona, a planet's atmosphere, a glyph's glow.
  float reach = kind.x < 0.5 ? 4.0 : (kind.x < 2.5 ? 1.6 : 2.6);
  float extent = px * reach;
  vec4 c = mapClip(v);
  vec2 corner = vertex_uv * 2.0 - 1.0;
  c.xy += corner * extent * 2.0 * mapScreen.zw * c.w;
  gl_Position = c;
  vQuad = corner * reach;
  vColor = vec4(color.rgb, color.a * mapFade.y);
  vKind = vec4(kind.x, px, kind.z, kind.w);
  vLight = mat3(mapView) * light.xyz;
  vBasis = vec4(mapOrigin.w, projected, light.w, 0.0);
}
