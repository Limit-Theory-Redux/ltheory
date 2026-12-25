// The quad a stretch of a drive's trail is drawn on (paired with effect/drive_path.glsl, drawn by
// TravelSheathSystem), which works its light out along each pixel's ray: the quad only has to cover
// it. mWorld's translation is the stretch's point nearest the eye, camera-relative; its z axis the
// way the ship flew. Seen from there the quad faces the eye all along its length; with the eye in
// the gas it is the screen.
// drawUser[0]: x how far it reaches back along the trail from that point, y how far on, z how far
// the gas reaches from the trail's axis (world units).
#include vertex_scene
#include math

#define reachBack (drawUser[0].x)
#define reachOn (drawUser[0].y)
#define reachOut (drawUser[0].z)

void main() {
  VS_BEGIN
  vec3 centre = (mWorld * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
  vec3 axis = safeNorm((mWorld * vec4(0.0, 0.0, 1.0, 0.0)).xyz);
  vec3 toCam = eye - centre;
  float away = length(toCam);
  if (away < 1.3 * reachOut) {
    vec4 near = mProjInv * vec4(uv, -1.0, 1.0);
    pos = eye + mat3(mViewInv) * (near.xyz / near.w);
    gl_Position = vec4(uv, 0.0, 1.0);
    return;
  }
  vec3 r = cross(toCam / away, axis);
  float l = length(r);
  vec3 fallback = abs(axis.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
  r = l > 1e-4 ? r / l : safeNorm(cross(fallback, axis));
  // The gas is round: seen from close by, it stands out past a flat strip of its width.
  float half_ = reachOut * inversesqrt(1.0 - pow2(reachOut / away));
  pos = centre + half_ * uv.x * r + (uv.y < 0.0 ? -reachBack - reachOut : reachOn + reachOut) * axis;
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_END
}
