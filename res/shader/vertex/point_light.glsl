/* -- Point lights, instanced ---------------------------------------------------------
   One quad per light (`pass:drawMeshInstanced`), cut to the rectangle its sphere of
   reach covers on screen (fragment/light/point lights the surfaces inside it), so a
   shot's light far off costs a few pixels. Off the screen, behind the eye or smaller
   than a pixel it draws nothing; with the eye inside the sphere it covers the screen.
   The instance's matrix and colour carry the light:
     column 0  xyz its place, camera-relative; w its reach
     colour    rgb its colour times its intensity; a how much is left (0..1) of a light
               that lights a surface up to a limit, 0 for one without a limit
----------------------------------------------------------------------------- */

#include instanced

out vec3 worldOrigin;
out vec3 worldDir;
flat out vec4 vLight;
flat out vec4 vLightColor;

// Where a sphere of radius r, `side` beside and `ahead` before the eye, begins and ends across the
// view: the tangents of the two rays that graze it (far past the screen's edge where one is square to
// the view or behind).
vec2 grazing(float side, float ahead, float r) {
  float t2 = side * side + ahead * ahead - r * r;
  if (t2 <= 0.0) return vec2(-1e4, 1e4);
  float t = sqrt(t2);
  float low = ahead * t + side * r;
  float high = ahead * t - side * r;
  return vec2(low > 1e-6 * t2 ? (side * t - ahead * r) / low : -1e4,
              high > 1e-6 * t2 ? (side * t + ahead * r) / high : 1e4);
}

void main() {
  vLight = instance_matrix_col0;
  vLightColor = instance_color;
  vertPos = vertex_position;
  vertNormal = vertex_normal;
  normal = vertex_normal;
  instColor = instance_color;
  pos = vec3(0.0);
  flogz = 1.0;
  worldOrigin = vec3(0.0);

  float r = vLight.w;
  vec3 c = (mView * vec4(vLight.xyz, 1.0)).xyz;
  float ahead = c.z * mProj[2][3];
  vec2 lean = vec2(mProj[2][0], mProj[2][1]) / mProj[2][3];
  vec2 x = mProj[0][0] * grazing(c.x, ahead, r) + lean.x;
  vec2 y = mProj[1][1] * grazing(c.y, ahead, r) + lean.y;
  // A pixel wider all round, for the rasteriser's rounding.
  vec2 pixel = 2.0 / ubo_viewport.zw;
  vec2 low = clamp(vec2(x.x, y.x) - pixel, -1.0, 1.0);
  vec2 high = clamp(vec2(x.y, y.y) + pixel, -1.0, 1.0);
  bool seen = r > 0.0 && ahead + r > 0.0 && all(greaterThan(high - low, vec2(0.0)))
           && r * mProj[1][1] * ubo_viewport.w > max(ahead, 0.0);

  vec2 ndc = seen ? mix(low, high, vertex_uv * 0.5 + 0.5) : vec2(-2.0);
  uv = ndc * 0.5 + 0.5;
  // The near plane: far off, the unprojected point is lost in float32.
  vec4 near = mProjInv * vec4(ndc, -1.0, 1.0);
  worldDir = mat3(mViewInv) * (near.xyz / near.w);
  gl_Position = vec4(ndc, 0.0, 1.0);
}
