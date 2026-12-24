/* -- Smoke trails, instanced --------------------------------------------------------
   One quad per piece of a trail (`pass:drawMeshInstanced`), between two of its points;
   fragment/effect/smoke_trail.glsl shades it. The pieces share their ends' edges (each
   end is turned by the trail's own direction there, the same for both pieces), so a
   turning trail has no gaps or creases. The instance's matrix and colour carry the piece:
     column 0  xyz its newer end, camera-relative; w the trail's half width there
     column 1  the same of its older end
     column 2  xyz the trail's unit direction at the newer end (toward the older); w the age there (0..1)
     column 3  the same of the older end
     colour    rgb the ember's colour, a where the newer end is along the trail, in noise cells
----------------------------------------------------------------------------- */

#include instanced
#include math

// The scene fragment stages' environment maps come first in group 0.
#group 0
uniform samplerCube envMap;
uniform samplerCube irMap;
#include fog

// A noise cell of the smoke, in game units: its billows keep their size along the trail.
#define SMOKE_CELL 0.0025

flat out vec3 vEmber;
out vec4 vFog;
out float vAge;
out float vCell;
out float vBeyond;

void main() {
  uv = vertex_uv;
  vertPos = vertex_position;
  vertNormal = vertex_normal;
  normal = vertex_normal;
  instColor = instance_color;

  bool older = uv.y > 0.0;
  vec4 end = older ? instance_matrix_col1 : instance_matrix_col0;
  vec4 way = older ? instance_matrix_col3 : instance_matrix_col2;
  vec3 toEye = safeNorm(eye - end.xyz);
  vec3 across = cross(way.xyz, toEye);
  float turned = length(across);
  // Any side will do along the line of sight, or with the eye at this end (`toEye` is 0 there).
  vec3 side = turned > 1e-3 ? across / turned : normalize(ortho(way.xyz));
  // Seen down its length a piece is a round puff: its ends reach out as the trail turns to the eye.
  float reach = end.w * (1.0 - turned);
  vec3 outward = cross(toEye, side) * (older ? 1.0 : -1.0);

  vEmber = instance_color.rgb;
  vAge = way.w;
  float cells = length(instance_matrix_col1.xyz - instance_matrix_col0.xyz) / SMOKE_CELL;
  vCell = instance_color.a - (older ? cells : 0.0);
  vBeyond = (older ? 1.0 : -1.0) * (1.0 - turned);

  pos = end.xyz + side * (uv.x * end.w) + outward * reach;
  vFog = fogTo(pos);
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_INSTANCED_END
  // The log depth isn't linear, so a quad reaching behind the eye would be clipped well in front of it: the
  // fragment stage writes the depth, and only what is behind the eye is clipped here.
  gl_Position.z = 0.0;
}
