/* -- Engine lens flares, instanced ------------------------------------------------
   One screen-aligned quad per lit nozzle (`pass:drawMeshInstanced`), at the
   nozzle's own depth, so the hull in front of a nozzle cuts its flare;
   fragment/effect/engine_flare.glsl draws the glow and the streak.
   The instance's matrix and colour carry the flare, not a transform:
     column 0  xyz the nozzle, camera-relative; w the glow's radius
     column 1  x the streak's half length, y brightness; zw unused
     columns 2, 3  unused
     colour    rgb its colour
----------------------------------------------------------------------------- */

#include instanced

// The scene fragment stages' environment maps come first in group 0.
#group 0
uniform samplerCube envMap;
uniform samplerCube irMap;
#include fog

out vec2 vAt;
flat out vec4 vFlare;

void main() {
  uv = vertex_uv;
  vertPos = vertex_position;
  vertNormal = vertex_normal;
  normal = vertex_normal;
  instColor = instance_color;

  vec3 at = instance_matrix_col0.xyz;
  float radius = instance_matrix_col0.w;
  float longest = max(instance_matrix_col1.x, radius);
  // In glow radii.
  vAt = uv * vec2(longest / radius, 1.0);
  vFlare = vec4(instance_color.rgb * instance_matrix_col1.y * fogTo(at).a, longest / radius);
  pos = at + mViewInv[0].xyz * (uv.x * longest) + mViewInv[1].xyz * (uv.y * radius);
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_INSTANCED_END
}
