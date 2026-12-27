#include common
#include map_params
#include map_line

/* Orbits and belts of the map's star system (`Modules/Map/Render/MapRenderer`): a strip of segments
   round a unit circle (`vertex_position.x`/`.y`: the segment's start and end, in turns; `vertex_uv`:
   end and side), instanced by orbit. Texels at `mapCounts.z` + i*5: the centre relative to the eye
   and the radius; the u axis and the width in pixels; the v axis and the dash period; the colour; the
   flow (pixels a second along it), the pulse, and what it is: 1, a straight line (from the centre
   less radius times u to the centre plus it, which the strip runs along once); 0, an ellipse; below
   0, an ellipse seen close up: its first texel is then the point of the ellipse near the view instead
   of the centre, its angle the last number, and its segments bunch round that point (the more the
   further below 0). */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

#group 2
uniform sampler2D bodyData;

/* The angle from the near point of a strip's `x` (0..1), bunched towards it with `power` above 1. */
float nearAngle(float x, float power) {
  float s = 2.0 * x - 1.0;
  return 3.14159265 * sign(s) * pow(abs(s), power);
}

void main() {
  int b = int(mapCounts.z) + int(instanceIndex) * 5;
  vec4 cr = texelFetch(bodyData, mapTexel(b), 0);
  vec4 u = texelFetch(bodyData, mapTexel(b + 1), 0);
  vec4 v = texelFetch(bodyData, mapTexel(b + 2), 0);
  vec4 color = texelFetch(bodyData, mapTexel(b + 3), 0);
  vec4 extra = texelFetch(bodyData, mapTexel(b + 4), 0);
  bool straight = extra.z > 0.5;
  float a0 = vertex_position.x * 6.2831853;
  float a1 = vertex_position.y * 6.2831853;
  vec3 centre = cr.xyz;
  vec3 pa = straight ? cr.xyz + cr.w * (vertex_position.x * 2.0 - 1.0) * u.xyz
                     : cr.xyz + cr.w * (cos(a0) * u.xyz + sin(a0) * v.xyz);
  vec3 pb = straight ? cr.xyz + cr.w * (vertex_position.y * 2.0 - 1.0) * u.xyz
                     : cr.xyz + cr.w * (cos(a1) * u.xyz + sin(a1) * v.xyz);
  if (extra.z < 0.0) {
    // From the near point, so that only small terms are added close to it.
    float power = 1.0 - extra.z;
    float b0 = nearAngle(vertex_position.x, power);
    float b1 = nearAngle(vertex_position.y, power);
    vec3 radial = cr.w * (cos(extra.w) * u.xyz + sin(extra.w) * v.xyz);
    vec3 tangent = cr.w * (cos(extra.w) * v.xyz - sin(extra.w) * u.xyz);
    float h0 = sin(0.5 * b0);
    float h1 = sin(0.5 * b1);
    pa = cr.xyz + sin(b0) * tangent - 2.0 * h0 * h0 * radial;
    pb = cr.xyz + sin(b1) * tangent - 2.0 * h1 * h1 * radial;
    centre = cr.xyz - radial;
    a0 = mod(extra.w + b0, 6.2831853);
  }
  vec3 va = (mapView * vec4(pa, 1.0)).xyz;
  vec3 vb = (mapView * vec4(pb, 1.0)).xyz;
  // The dash pattern runs on along the curve: its length on screen, about (round the circle, or the
  // line's).
  vec3 vc = (mapView * vec4(centre, 1.0)).xyz;
  float radiusPx = cr.w * mapProj[1][1] * 0.5 * mapScreen.y / max(-vc.z, 1e-12);
  float along0 = (straight ? vertex_position.x * 2.0 : a0) * radiusPx;
  float t = vertex_uv.x;
  vec4 position;
  mapLineVertex(va, vb, t, vertex_uv.y * 2.0 - 1.0, u.w, along0, 0.0, position);
  gl_Position = position;
  vColor = vec4(color.rgb, color.a * mapFade.y);
  vStyle = vec4(u.w, extra.x, v.w, extra.y);
}
