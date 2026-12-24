/* -- Engine plumes, instanced -----------------------------------------------------
   One quad per nozzle (`pass:drawMeshInstanced`), cut to the outline of the widening
   jet its gas fills as seen from the eye; fragment/effect/engine_plume_draw.glsl
   lights it along each pixel's ray. With the eye in the gas the quad is the screen.
   The instance's matrix and colour carry the plume, not a transform:
     column 0  xyz the nozzle, camera-relative; w the drive's type (`Enums.PlumeType`)
     column 1  xyz the unit direction the gas leaves in; w the plume's length
     column 2  x the gas's half width at its tip, y the ship's seed, z throttle (0 .. 1), w samples
     column 3  x its half width at the nozzle, as a share of the tip's
     colour    rgb the engine's colour
----------------------------------------------------------------------------- */

#include instanced
#include math

// The scene fragment stages' environment maps come first in group 0.
#group 0
uniform samplerCube envMap;
uniform samplerCube irMap;
#include fog

flat out vec4 vNozzle;
flat out vec4 vBack;
flat out vec4 vLook;
flat out vec4 vColor;
flat out vec3 vAcross;
flat out float vRoot;
out float vFog;

void main() {
  uv = vertex_uv;
  vertPos = vertex_position;
  vertNormal = vertex_normal;
  normal = vertex_normal;
  instColor = instance_color;

  vec3 a = instance_matrix_col0.xyz - eye;
  vec3 back = instance_matrix_col1.xyz;
  float len = instance_matrix_col1.w;
  float width = instance_matrix_col2.x;
  vRoot = clamp(instance_matrix_col3.x, 0.0, 1.0);
  vec3 b = a + back * len;

  vNozzle = vec4(a, instance_matrix_col0.w);
  vBack = vec4(back, len);
  vLook = instance_matrix_col2;
  vAcross = normalize(ortho(back));

  // The eye from the plume's axis: in the gas there is no outline to cut to.
  vec3 nearest = a + back * clamp(-dot(a, back), 0.0, len);
  float away = length(nearest);
  // A pixel at the nearest gas, in half widths: what its thin core is never drawn under.
  float pixel = 2.0 * max(away, width) / (mProj[1][1] * ubo_viewport.w * width);
  vColor = vec4(instance_color.rgb, pixel);

  if (away < width * 1.5) {
    vec2 ndc = uv;
    vec4 near = mProjInv * vec4(ndc, -1.0, 1.0);
    pos = eye + mat3(mViewInv) * (near.xyz / near.w);
    vFog = fogTo(eye + nearest).a;
    gl_Position = vec4(ndc, 0.0, 1.0);
    flogz = 1.0;
    return;
  }

  vec3 toEyeA = normalize(-a), toEyeB = normalize(-b);
  vec3 side = cross(back, normalize(-(a + b)));
  float turned = length(side);
  side = turned > 1e-3 ? side / turned : normalize(ortho(toEyeA));
  // The outline of the two round ends and all between them, as sizes on the view's sphere: the nozzle's `ra`,
  // the wide tip's `rb` (a round end stands a little outside its own radius, more so close by), `apart` them.
  float da = length(a), db = length(b);
  float ra = width * vRoot / da, rb = width / db;
  ra *= inversesqrt(max(1.0 - ra * ra, 0.2));
  rb *= inversesqrt(max(1.0 - rb * rb, 0.2));
  float apart = length(toEyeA - toEyeB);
  // The quad's sides touch both: they lean by the outline's own angle, up to a limit past which a wide tip
  // seen nearly end on would draw them out to nowhere.
  float lean = clamp((rb - ra) / max(apart, 1e-9), -0.7, 0.7);
  float past = max(ra, rb - apart);
  float at = max(ra, rb - apart * lean);
  bool far = uv.y > 0.0;
  float beyond = far ? max(rb, ra - apart) : past;
  float half_ = (at + (far ? apart + beyond : -beyond) * lean) * inversesqrt(1.0 - lean * lean);
  vec3 outward = far ? cross(toEyeB, side) : -cross(toEyeA, side);
  pos = eye + (far ? b : a) + (side * (uv.x * half_) + outward * beyond) * (far ? db : da);
  vFog = fogTo(pos).a;
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_INSTANCED_END
  // The log depth isn't linear, so a quad reaching behind the eye would be clipped well in front of it: the
  // fragment stage writes the depth, and only what is behind the eye is clipped here.
  gl_Position.z = 0.0;
}
