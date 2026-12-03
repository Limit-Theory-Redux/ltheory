// The ribbon a drive's path is drawn on (paired with effect/drive_path.glsl, drawn by
// TravelSheathSystem). mWorld's translation is the path's point nearest the eye, camera-relative;
// its z axis the way the ship flew. Seen from there the ribbon faces the eye all along its length.
// drawUser[0]: x how far it reaches back along the path from that point, y how far on, z its half
// width (world units). uv.y runs from its back end (-1) to its far end (+1), uv.x across it.
#include vertex_scene
#include math

#define reachBack (drawUser[0].x)
#define reachOn (drawUser[0].y)
#define halfWidth (drawUser[0].z)

void main() {
  VS_BEGIN
  vec3 centre = (mWorld * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
  vec3 axis = safeNorm((mWorld * vec4(0.0, 0.0, 1.0, 0.0)).xyz);
  vec3 toCam = safeNorm(eye - centre);
  vec3 r = cross(toCam, axis);
  float l = length(r);
  vec3 fallback = abs(axis.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
  r = l > 1e-4 ? r / l : safeNorm(cross(fallback, axis));
  float along = uv.y < 0.0 ? uv.y * reachBack : uv.y * reachOn;
  vec3 wp = centre + halfWidth * uv.x * r + along * axis;
  pos = wp;
  // Across it (the fragment stage measures the gas's spread from the path's axis with it), and
  // along it (how directly the eye looks down it).
  normal = r;
  vertNormal = axis;
  gl_Position = mProj * (mView * vec4(wp, 1.0));
  VS_END
}
