/* -- Lines of a hologram -------------------------------------------------------------
   Thin lines in space that face the eye all along their length (HoloLines), paired with
   effect/berth_guide.glsl. A vertex lies on its line; it is moved to the line's side here.

   vertex_normal   the line's direction there, as long as the line is half as wide (mesh units)
   uv.x            how bright the line is
   uv.y            the side of the line the vertex goes to, -1 or 1
   A light is a line about as short as it is wide. All its vertices lie in its middle: uv.x is below 0 at its
   start, and |uv.y| is 2 more than its half length in its half width.

   A line never gets narrower than `LEAST_PX` pixels: a far one stays unbroken, and is drawn
   weaker by the width it was given. A light doesn't get shorter than `LIGHT_PX` pixels as it's seen, from
   any side: it would fall between the pixels and flicker. It's as much weaker as it got longer. The quad is `GLOW` times as wide as its line, for the glow.
----------------------------------------------------------------------------- */

#include vertex_scene

#define LEAST_PX 0.8
#define LIGHT_PX 1.5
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
    vec3 dir = along / max(halfWidth, 1e-12);
    // How much of its length shows from here: little of one that points at the eye.
    float seen = max(length(cross(dir, eye - at)) / max(away, 1e-12), 0.05);
    float halfLength = (part - 2.0) * halfWidth;
    float drawn = max(halfLength, LIGHT_PX * pixel / seen);
    lineShare *= halfLength / max(drawn, 1e-12);
    at += dir * drawn * sign(vertex_uv.x);
  }
  uv = vec2(abs(vertex_uv.x), way);
  vec3 side = cross(along, eye - at);
  float l = length(side);
  side = l > 1e-12 ? side / l : vec3(0.0);
  pos = at + side * way * shown * GLOW;
  normal = vec3(0.0, 0.0, 1.0);
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_END
}
