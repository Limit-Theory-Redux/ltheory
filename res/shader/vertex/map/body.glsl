#include common
#include map_params

/* Stars, planets, moons, stations, ships, gates, ore fields, rocks, wrecks and cargo of the map's star system (`Modules/Map/Render/MapRenderer`):
   a unit quad each, instanced by index, its data from the system's texture (texels i*4 .. i*4+3: the
   position relative to the eye and the radius; colour and intensity; kind, smallest size in pixels,
   seed, highlight; the direction to the star). A body is as large as it is on screen, but never
   smaller than its kind's smallest size. A station's or a ship's glyph is a symbol: it grows with its
   body only up to 24 pixels, past which the body itself (the rendered scene's) is what to look at.

   A star, planet or moon is a sphere seen in perspective, as the rendered scene shows it under the
   map: its quad is the screen's box round the sphere's outline (its glow's), and the fragment casts
   the eye's ray at the sphere. Off the view's axis a sphere's outline is an ellipse, larger and
   farther out than a disc of its radius at its depth. */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

out vec2 vQuad;
flat out vec4 vColor;
flat out vec4 vKind;
flat out vec3 vLight;
flat out vec4 vBasis;
out vec2 vNdc;
flat out vec4 vSphere;

#group 2
uniform sampler2D bodyData;

/* The screen's span (normalized device coordinates, along one axis) of a sphere at `a` across and `z`
   in front of the eye (z > r) with radius `r`: the slopes of the two planes through the eye that touch
   it, times the projection's scale on that axis. */
vec2 sphereSpan(float a, float z, float r, float scale) {
  float t = sqrt(max(a * a + z * z - r * r, 0.0));
  float d = z * z - r * r;
  return vec2(a * z - r * t, a * z + r * t) / d * scale;
}

void main() {
  int b = int(instanceIndex) * 4;
  vec4 pr = texelFetch(bodyData, mapTexel(b), 0);
  vec4 color = texelFetch(bodyData, mapTexel(b + 1), 0);
  vec4 kind = texelFetch(bodyData, mapTexel(b + 2), 0);
  vec4 light = texelFetch(bodyData, mapTexel(b + 3), 0);
  vec3 v = (mapView * vec4(pr.xyz, 1.0)).xyz;
  float dist = -v.z;
  bool sphere = kind.x < 2.5;
  bool footprint = kind.x > 6.5 && kind.x < 7.5;
  // How far past the body the quad reaches: a star's corona, a planet's atmosphere, a glyph's glow.
  float reach = kind.x < 0.5 ? 4.0 : (sphere ? 1.6 : (footprint ? 1.3 : 2.6));
  float pixelsPerUnit = mapProj[1][1] * 0.5 * mapScreen.y;
  // A sphere whose centre is at or behind the eye's plane fills the screen: as large as it gets.
  float projected = dist > 0.0 ? pr.w * pixelsPerUnit / dist : mapScreen.y;
  // A glyph grows with its body up to the largest a glyph gets.
  // (a rock of a belt or ring is drawn as large as it is).
  float glyphMaxPx = kind.x > 8.5 && kind.x < 9.5 ? mapScreen.y : 24.0;
  float px = sphere ? max(projected, kind.y) : clamp(projected, kind.y, max(kind.y, glyphMaxPx));
  // A sphere is drawn at its smallest size by growing it to that size where it is.
  float radius = max(pr.w, kind.y * dist / pixelsPerUnit);
  float outer = radius * reach;
  bool behind = sphere ? dist <= -outer : dist <= 0.0;
  if (behind || color.a <= 0.0) {
    gl_Position = MAP_CULLED;
    return;
  }
  vec2 corner = vertex_uv * 2.0 - 1.0;
  if (sphere) {
    // The box round the glow's outline, or the whole screen when the glow reaches the eye's plane.
    vec4 box = vec4(-1.0, -1.0, 1.0, 1.0);
    if (dist > outer * 1.0001) {
      vec2 sx = sphereSpan(v.x, dist, outer, mapProj[0][0]);
      vec2 sy = sphereSpan(v.y, dist, outer, mapProj[1][1]);
      box = clamp(vec4(sx.x, sy.x, sx.y, sy.y), -1.0, 1.0);
    }
    vNdc = mix(box.xy, box.zw, vertex_uv);
    gl_Position = vec4(vNdc, 0.5, 1.0);
    vQuad = corner * reach;
  } else {
    vec4 c = mapClip(v);
    // A footprint lies on the plane: squashed as the plane is seen (light.w, 0 edge-on .. 1 from above).
    vec2 stretch = footprint ? vec2(1.0, max(light.w, 0.08)) : vec2(1.0);
    c.xy += corner * stretch * px * reach * 2.0 * mapScreen.zw * c.w;
    gl_Position = c;
    vQuad = corner * reach;
    vNdc = vec2(0.0);
  }
  vSphere = vec4(v, radius);
  vColor = vec4(color.rgb, color.a * mapFade.y);
  vKind = vec4(kind.x, px, kind.z, kind.w);
  vLight = mat3(mapView) * light.xyz;
  vBasis = vec4(mapOrigin.w, projected, light.w, 0.0);
}
