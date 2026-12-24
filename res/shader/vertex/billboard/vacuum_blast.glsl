// The billboard of a blast's gas (include/vacuum_blast, paired with effect/vacuum_blast): it covers
// the sphere of the gas that can still be seen.
#include vertex_scene
#include math
#include vacuum_blast

// Nearer than this many radii, the eye sees the sphere wider than a quad at its middle covers (and
// inside it, all round): the quad fills the screen instead (the fragment stage marches rays from
// the eye, so where the quad lies doesn't change what it draws).
const float CLOSE_RADII = 1.6;

void main() {
  VS_BEGIN
  float radius = size * blastReach() * blastEdge();
  float away = length(eye - origin);
  if (away < radius * CLOSE_RADII) {
    // As near the camera as the sphere allows, or just in front of it from inside.
    float n = max((away - radius) * 0.9, radius * 0.01);
    vec3 viewPos = vec3(uv.x / mProj[0][0], uv.y / mProj[1][1], -1.0) * n;
    // Back to the world's axes (camera-relative): the view matrix's rotation, transposed.
    pos = transpose(mat3(mView)) * (viewPos - mView[3].xyz);
    gl_Position = mProj * vec4(viewPos, 1.0);
  } else {
    vec3 look = normalize(eye - origin);
    vec3 right = normalize(cross(look, up));
    vec3 over = cross(right, look);
    // The rays that graze the sphere cross the plane through its middle this far out.
    float reaches = radius / sqrt(1.0 - pow2(radius / away));
    pos = origin + (right * uv.x + over * uv.y) * reaches;
    gl_Position = mProj * (mView * vec4(pos, 1.0));
  }
  VS_END
}
