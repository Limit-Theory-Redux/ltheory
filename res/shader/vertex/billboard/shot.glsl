/* -- Shots and muzzle flashes, instanced ------------------------------------------
   One quad per shot (`pass:drawMeshInstanced`), cut to the outline of its head and
   the streak behind it as seen from the eye; fragment/effect/shot.glsl lights it.
   The instance's matrix and colour carry the shot, not a transform:
     column 0  xyz the head, camera-relative; w its style
     column 1  xyz the unit direction from the head down its streak; w the streak's length
     column 2  x the head's size, y the streak's half width, z seed, w brightness
     column 3  x how far through its life a flash is (0 .. 1)
     colour    rgb its colour
   The fog in front is looked up here, once a corner: a shot is far smaller than a
   cell of the fog's grid.
----------------------------------------------------------------------------- */

#include instanced
#include math

// The scene fragment stages' environment maps come first in group 0.
#group 0
uniform samplerCube envMap;
uniform samplerCube irMap;
#include fog

flat out vec4 vHead;
flat out vec4 vBack;
flat out vec4 vLook;
flat out vec4 vSide;
flat out vec3 vColor;
flat out float vSince;
out float vFog;

#define STYLE_BOLT 0.0
#define STYLE_SLUG 2.0
#define STYLE_TRACER 3.0

void main() {
  uv = vertex_uv;
  vertPos = vertex_position;
  vertNormal = vertex_normal;
  normal = vertex_normal;
  instColor = instance_color;

  vec3 a = instance_matrix_col0.xyz - eye;
  float style = instance_matrix_col0.w;
  vec3 back = instance_matrix_col1.xyz;
  float len = instance_matrix_col1.w;
  float head = instance_matrix_col2.x;
  // Its streak is never thinner than a line the pixels can show.
  float pixel = 2.0 / (mProj[1][1] * ubo_viewport.w);
  float halfWidth = max(instance_matrix_col2.y, length(a) * pixel * 1.5);

  // The bolts' and slugs' light is gathered at a point: their halo ends sooner.
  bool narrow = abs(style - STYLE_BOLT) < 0.5 || abs(style - STYLE_SLUG) < 0.5 || abs(style - STYLE_TRACER) < 0.5;
  float reachA = max(head * (narrow ? 0.7 : 1.0), halfWidth * 1.2);

  vec3 b = a + back * len;
  vec3 toEyeA = safeNorm(-a);
  vec3 toEyeB = dot(b, b) > 1e-12 ? normalize(-b) : toEyeA;
  vec3 across = cross(back, safeNorm(-(a + b)));
  float turned = length(across);
  vec3 side = turned > 1e-3 ? across / turned : normalize(ortho(toEyeA));

  // Seen end on the streak lies within the head's halo: its end is then as wide as the head's.
  float shown = len * turned;
  float reachB = mix(reachA, halfWidth * 1.2, smoothstep(reachA, reachA * 3.0, shown));

  bool far = uv.y > 0.0;
  vec3 outward = far ? cross(toEyeB, side) : -cross(toEyeA, side);
  float reach = far ? reachB : reachA;
  vec3 at = (far ? b : a) + (side * uv.x + outward) * reach;

  vHead = vec4(a, head);
  vBack = vec4(back, len);
  vLook = vec4(style, halfWidth, instance_matrix_col2.z, instance_matrix_col2.w);
  // How many pixels the head's size covers: far off, its detail is not worth drawing.
  float pixels = head / max(length(a) * pixel, 1e-9);
  vSide = vec4(side, pixels);
  vColor = instance_color.rgb;
  vSince = instance_matrix_col3.x;

  pos = at + eye;
  vFog = fogTo(pos).a;
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_INSTANCED_END
  // The log depth isn't linear, so a quad reaching behind the eye would be clipped well in front of it: the
  // fragment stage writes the depth, and only what is behind the eye is clipped here.
  gl_Position.z = 0.0;
}
