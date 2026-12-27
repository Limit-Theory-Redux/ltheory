/* -- Map lines ------------------------------------------------------------------
   A line between two view-space points as a quad expanded in screen space: the
   quad is as wide as the line and its glow, and runs past both ends by as much
   for round caps. A point behind the eye is moved along the line to the near
   plane first. Needs `map_params` included first.
----------------------------------------------------------------------------- */

// vLine: pixels across the line (signed), and along it from its start.
// vStyle: width in pixels, flow speed in pixels a second, dash period in pixels, pulse.
// vMeta: length in pixels, time.
out vec2 vLine;
out vec4 vColor;
flat out vec4 vStyle;
flat out vec2 vMeta;

/* The vertex of the quad at `t` (0 at a, 1 at b) on `side` (-1 or 1); false when the whole line is
   behind the eye. `along0` offsets the pixels along (a dash pattern continued over segments). With
   `caps` 0 the quad stops at the ends: the segments of a closed curve meet there, and caps would add
   their light again where they overlap. */
bool mapLineVertex(vec3 va, vec3 vb, float t, float side, float width, float along0, float caps, out vec4 position) {
  float nearZ = -max(mapScale.x * 1e-4, 1e-20);
  if (va.z > nearZ && vb.z > nearZ) {
    position = MAP_CULLED;
    return false;
  }
  if (va.z > nearZ) va = mix(va, vb, (va.z - nearZ) / (va.z - vb.z));
  if (vb.z > nearZ) vb = mix(vb, va, (vb.z - nearZ) / (vb.z - va.z));
  vec4 ca = mapProj * vec4(va, 1.0);
  vec4 cb = mapProj * vec4(vb, 1.0);
  vec2 half_ = 0.5 * mapScreen.xy;
  vec2 sa = ca.xy / ca.w * half_;
  vec2 sb = cb.xy / cb.w * half_;
  vec2 d = sb - sa;
  float len = length(d);
  vec2 dir = len > 1e-4 ? d / len : vec2(1.0, 0.0);
  vec2 nrm = vec2(-dir.y, dir.x);
  float extent = 0.5 * width + max(3.0, width * 2.0);
  vec2 p = mix(sa, sb, t) + nrm * side * extent + dir * (t * 2.0 - 1.0) * extent * caps;
  position = vec4(p / half_, 0.5, 1.0);
  vLine = vec2(side * extent, along0 + t * len + (t * 2.0 - 1.0) * extent * caps);
  // Without caps nothing lies past the ends: the length is never exceeded.
  vMeta = vec2(caps > 0.0 ? along0 + len : 1e9, mapOrigin.w);
  return true;
}
