// Draw-block billboard of the volumetric explosion (paired with
// effect/explosion_volume_draw.glsl): the same slots as quadpos_draw.glsl -
// the camera-relative centre is drawUser[1].xyz, the size drawUser[1].w and
// the camera's up vector drawUser[2].xyz - but the quad half-extent
// overshoots `size` so turbulent plumes extending past the unit shell are
// never clipped by the geometry.
#include vertex_scene
#include math

#define origin (drawUser[1].xyz)
#define size (drawUser[1].w)
#define up (drawUser[2].xyz)

#define age (drawUser[0].x)

// The fragment stage's `animSpeed` and front radius, and its reach
// (fragment/effect/explosion_volume_draw.glsl): the billboard covers the
// sphere the fire reaches at its age, with a margin for perspective.
const float animSpeed = 0.42;
const float QUAD_MARGIN = 1.08;
// Nearer than this many reaches, the camera sees the fire's sphere wider than a quad at its centre
// covers (and inside it, all round): the quad fills the screen instead (the fragment stage marches
// rays from the eye, so where the quad lies does not change what it draws).
const float CLOSE_REACHES = 1.6;

void main() {
  VS_BEGIN
  float R = 1.15 * (1.0 - exp(-1.5 * animSpeed * age));
  float reach = size * min(1.46, 1.3 * R + 0.25);
  float distance = length(eye - origin);
  if (distance < reach * CLOSE_REACHES) {
    // A screen-filling quad, as near the camera as the fire's sphere allows (or just in front of it
    // from inside): its corners at the screen's corners, `n` in front of the eye.
    float n = max((distance - reach) * 0.9, reach * 0.01);
    vec3 viewPos = vec3(uv.x / mProj[0][0], uv.y / mProj[1][1], -1.0) * n;
    // Back to the world's axes (camera-relative): the view matrix's rotation, transposed.
    pos = transpose(mat3(mView)) * (viewPos - mView[3].xyz);
    gl_Position = mProj * vec4(viewPos, 1.0);
  } else {
    vec4 wp = vec4(vertPos + origin, 1.0);
    vec3 look = normalize(eye - wp.xyz);
    vec3 right = cross(look, up);
    float quad = reach / size * QUAD_MARGIN;
    wp.xyz += size * quad * uv.x * right;
    wp.xyz += size * quad * uv.y * up;
    pos = wp.xyz;
    gl_Position = mProj * (mView * wp);
  }
  VS_END
}
