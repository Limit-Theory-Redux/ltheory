/* -- Beams -------------------------------------------------------------------------
   The quad that covers a beam from its muzzle to where it ends (mesh uv.y 0 and 1),
   as wide at each end as the beam is there: never under a pixel or so, which its
   light is spread over (fragment/effect/beam_*.glsl work it out per pixel).
     mWorld[3]     the muzzle, camera-relative
     drawUser[0]   rgb colour, w brightness
     drawUser[1]   x half width, y length, z seed, w seconds (wrapped)
     drawUser[2]   xyz the unit direction from muzzle to end, w the least half width
                   on screen, as a share of the distance
----------------------------------------------------------------------------- */
#include vertex_scene
#include math

// The scene fragment stages' environment maps come first in group 0.
#group 0
uniform samplerCube envMap;
uniform samplerCube irMap;
#include fog

// The least half width a beam is drawn with, in pixels (include/beam has it too).
#define BEAM_PIXELS 1.5

flat out vec3 vSide;
out float vFog;

void main() {
  VS_BEGIN
  vec3 a = mWorld[3].xyz - eye;
  vec3 dir = drawUser[2].xyz;
  vec3 at = a + dir * (drawUser[1].y * uv.y);
  // Across the beam as the eye sees it: the same all along it, the eye and the beam span a plane.
  vec3 across = cross(dir, -a);
  float off = length(across);
  vSide = off > 1e-6 ? across / off : normalize(ortho(dir));
  // Looked down its length the quad would be a line: it turns to face the eye.
  vec3 toEye = safeNorm(-at);
  float least = max(drawUser[2].w, BEAM_PIXELS * 2.0 / (mProj[1][1] * ubo_viewport.w));
  float halfWidth = max(drawUser[1].x, length(at) * least) * 1.1;
  vec3 onward = cross(toEye, vSide) * (uv.y > 0.5 ? 1.0 : -1.0);
  pos = at + (vSide * uv.x + onward) * halfWidth + eye;
  vFog = fogTo(pos).a;
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_END
  // The log depth isn't linear, so a quad reaching behind the eye would be clipped well in front of it: the
  // fragment stage writes the depth, and only what is behind the eye is clipped here.
  gl_Position.z = 0.0;
}
