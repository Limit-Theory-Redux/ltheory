// The quads of the travel drive's effects (paired with effect/jumpfx_draw.glsl,
// drawn by JumpEffectSystem). mWorld's translation is the effect's centre,
// camera-relative; its z axis the way the ship flies. drawUser[0].w is the
// shape, drawUser[1].xy its size:
//   0, 1, 4  a sprite facing the camera, drawUser[1].x its half size
//   2        a streak along z, facing the camera round it: drawUser[1].x its
//            half width, drawUser[1].y its half length
//   3        a disc across z (the shockwave): drawUser[1].x its radius
#include vertex_scene
#include math

#define shape (drawUser[0].w)
#define size (drawUser[1].xy)

void main() {
  VS_BEGIN
  vec3 centre = (mWorld * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
  vec3 axis = safeNorm((mWorld * vec4(0.0, 0.0, 1.0, 0.0)).xyz);
  vec3 toCam = safeNorm(eye - centre);
  vec3 wp;
  if (shape > 2.5 && shape < 3.5) {
    // The disc: in the plane across the axis.
    vec3 a = abs(axis.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    vec3 r = safeNorm(cross(a, axis));
    vec3 u = cross(axis, r);
    wp = centre + size.x * (uv.x * r + uv.y * u);
  } else if (shape > 1.5 && shape < 2.5) {
    // The streak: long along the axis, as wide as it can be seen from here.
    vec3 r = cross(toCam, axis);
    float l = length(r);
    vec3 fallback = abs(axis.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    r = l > 1e-4 ? r / l : safeNorm(cross(fallback, axis));
    wp = centre + size.x * uv.x * r + size.y * uv.y * axis;
  } else {
    vec3 up0 = abs(toCam.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    vec3 r = safeNorm(cross(up0, toCam));
    vec3 u = cross(toCam, r);
    wp = centre + size.x * (uv.x * r + uv.y * u);
  }
  pos = wp;
  gl_Position = mProj * (mView * vec4(wp, 1.0));
  VS_END
}
