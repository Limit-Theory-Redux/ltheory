#include common
#include map_params

/* Galaxy systems as points of light (`Modules/Map/Render/MapRenderer`): a unit quad per system,
   instanced by index, its data from the galaxy's style textures (texels i*4 .. i*4+3: position and
   base size; colour and intensity; ring colour and alpha; size scale, haze, marker, pulse). The
   quad is sized in pixels, a little larger near the eye, and spans the halo. */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

out vec2 vQuad;
flat out vec4 vColor;
flat out vec4 vRing;
flat out vec4 vMisc;

#group 2
uniform sampler2D styleOld;
uniform sampler2D styleNew;

void main() {
  int i = int(instanceIndex);
  int b = i * 4;
  float k = mapFade.x;
  vec4 geo = texelFetch(styleNew, mapTexel(b), 0);
  vec4 color = mix(texelFetch(styleOld, mapTexel(b + 1), 0), texelFetch(styleNew, mapTexel(b + 1), 0), k);
  vec4 ring = mix(texelFetch(styleOld, mapTexel(b + 2), 0), texelFetch(styleNew, mapTexel(b + 2), 0), k);
  vec4 miscOld = texelFetch(styleOld, mapTexel(b + 3), 0);
  vec4 miscNew = texelFetch(styleNew, mapTexel(b + 3), 0);
  vec4 misc = mix(miscOld, miscNew, k);
  misc.z = k < 0.5 ? miscOld.z : miscNew.z;

  vec3 v = (mapView * vec4(mapShaped(geo.xyz) + mapOrigin.xyz, 1.0)).xyz;
  float dist = -v.z;
  if (dist <= 0.0 || misc.x <= 0.0) {
    gl_Position = MAP_CULLED;
    return;
  }
  float hidden = (float(i) == mapFade.z) ? mapFade.w : 0.0;
  float alpha = mapFade.y * mapDepthFade(dist, 0.3) * (1.0 - hidden);
  if (alpha <= 0.001) {
    gl_Position = MAP_CULLED;
    return;
  }
  // Nearer than the focus is larger, farther smaller, within bounds.
  float near = clamp(mapScale.x / dist, 0.6, 1.9);
  float px = geo.w * misc.x * mix(1.0, near, 0.6);
  float extent = px * 4.0;

  vec4 c = mapClip(v);
  vec2 corner = vertex_uv * 2.0 - 1.0;
  c.xy += corner * extent * 2.0 * mapScreen.zw * c.w;
  gl_Position = c;

  vQuad = corner * 4.0;
  vColor = vec4(color.rgb, color.a * alpha);
  vRing = ring;
  vMisc = vec4(misc.z, misc.w, mapOrigin.w, mapCounts.w);
}
