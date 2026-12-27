/* -- Smoke trails, instanced --------------------------------------------------------
   One quad per piece of a trail (`pass:drawMeshInstanced`), between two of its points;
   fragment/effect/smoke_trail.glsl shades it. The pieces share their ends' edges (each
   end is turned by the trail's own direction there, the same for both pieces), so a
   turning trail has no gaps or creases. Seen at a slant a piece reaches past its ends into
   the next ones, and each gives way to the next over that stretch: together they are one
   even trail with no seams. The instance's matrix and colour carry the piece:
     column 0  xyz its newer end, camera-relative; w the trail's half width there
     column 1  the same of its older end
     column 2  xyz the trail's unit direction at the newer end (toward the older); w the age there (0..1)
               plus 2 * floor(NEW_STEPS * how far behind the missile it is, in lengths the trail comes in over)
     column 3  the same of the older end
     colour    r the ember's colour, 8 bits a channel of 0 .. 4; g how much of the trail is left at the newer
               end, b at the older (0 where it began); a where the newer end is along the trail, in noise cells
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
// Steps to one such length (`ProjectileRenderSystem` packs it by them).
#define NEW_STEPS 64.0

flat out vec3 vEmber;
out vec4 vFog;
out float vAge;
out float vCell;
out float vNew;
out float vLeft;
out float vRun;
flat out vec4 vSpan;

// How far an end reaches past itself: seen down its length a piece is a round puff.
float reachOf(vec4 end, vec3 way) {
  vec3 toEye = eye - end.xyz;
  return end.w * (1.0 - length(cross(way, toEye)) / max(length(toEye), 1e-9));
}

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
  vec2 reach = max(vec2(reachOf(instance_matrix_col0, instance_matrix_col2.xyz),
                        reachOf(instance_matrix_col1, instance_matrix_col3.xyz)), 1e-7);
  vec3 outward = cross(toEye, side) * (older ? reach.y : -reach.x);

  // Its length as seen from here, and how much more smoke a look along it goes through than one across.
  vec3 whole = instance_matrix_col1.xyz - instance_matrix_col0.xyz;
  vec3 middle = eye - 0.5 * (instance_matrix_col0.xyz + instance_matrix_col1.xyz);
  float sine = length(cross(whole, middle)) / max(length(whole) * length(middle), 1e-12);
  float shown = length(whole) * max(sine, 0.05);
  vSpan = vec4(reach, shown, 1.0 / max(sine, 0.5));
  vRun = older ? reach.x + shown + reach.y : 0.0;

  float packed = instance_color.r;
  vEmber = vec3(floor(packed / 65536.0), floor(mod(packed, 65536.0) / 256.0), mod(packed, 256.0)) * (4.0 / 255.0);
  vLeft = older ? instance_color.b : instance_color.g;
  float steps = floor(way.w * 0.5);
  vAge = way.w - 2.0 * steps;
  vNew = steps / NEW_STEPS;
  vCell = instance_color.a - (older ? length(whole) / SMOKE_CELL : 0.0);

  pos = end.xyz + side * (uv.x * end.w) + outward;
  vFog = fogTo(pos);
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_INSTANCED_END
}
