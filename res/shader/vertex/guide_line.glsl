/* -- Lines of a hologram -------------------------------------------------------------
   Thin lines in space that face the eye all along their length (HoloLines), paired with
   effect/berth_guide.glsl. A vertex lies on its line; it is moved to the line's side here.

   vertex_normal   the line's direction there, as long as the line is half as wide (mesh units)
   uv.x            how bright the line is
   uv.y            the side of the line the vertex goes to, -1 or 1; a light's (a line as short as it is
                   wide) are -2 and 2 at its start, -3 and 3 at its end

   A line never gets narrower than `LEAST_PX` pixels: a far one stays unbroken, and is drawn
   weaker by the width it was given. A light doesn't get shorter than that either: it would fall between
   the pixels and flicker. The quad is `GLOW` times as wide as its line, for the glow.
----------------------------------------------------------------------------- */

#include vertex_scene

#define LEAST_PX 0.8
#define GLOW 4.0

out vec3 objPos;
out float lineShare;

void main() {
  VS_BEGIN
  objPos = vertex_position;
  vec3 at = (mWorld * vec4(vertex_position, 1.0)).xyz;
  vec3 along = (mWorld * vec4(vertex_normal, 0.0)).xyz;
  float halfWidth = length(along);
  float away = length(eye - at);
  // Half a pixel's width that far off.
  float pixel = away / max(mProj[1][1] * ubo_viewport.w, 1e-6);
  float shown = max(halfWidth, LEAST_PX * pixel);
  lineShare = sqrt(halfWidth / max(shown, 1e-12));
  float part = abs(vertex_uv.y), way = sign(vertex_uv.y);
  if (part > 1.5) {
    at += along / max(halfWidth, 1e-12) * (shown - halfWidth) * (part > 2.5 ? 1.0 : -1.0);
    lineShare *= lineShare;
  }
  uv.y = way;
  vec3 side = cross(along, eye - at);
  float l = length(side);
  side = l > 1e-12 ? side / l : vec3(0.0);
  pos = at + side * way * shown * GLOW;
  normal = vec3(0.0, 0.0, 1.0);
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_END
}
