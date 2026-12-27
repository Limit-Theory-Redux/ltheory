#include common
#include map_params

/* Territory volumes (`Modules/Map/Render/MapRenderer`, over `vertex/fullscreen_ndc`): the territory
   floor (its texture, `vertex/map/territory`) raised through the galaxy's slab, `mapShape.z` light years either side of
   its plane, as tinted glass: a faint body of colour inside each territory, brighter walls where two
   meet or one runs out, both fading towards the slab's faces. A short march along each pixel's ray
   through the slab, one texture read a step. Additive; `mapShape.y` is its strength. */

in vec2 uv;

layout(location = 0) out vec4 outColor;

#group 2
uniform sampler2D territory;

const int STEPS = 24;

float hash(vec2 p) {
  return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

float lum(vec3 c) {
  return max(c.r, max(c.g, c.b));
}

void main() {
  float T = mapShape.z * max(mapShape.x, 0.0);
  if (mapShape.y <= 0.001 || T <= 0.0) discard;
  vec2 ndc = uv * 2.0 - 1.0;
  vec3 vd = normalize(vec3(ndc.x / mapProj[0][0], ndc.y / mapProj[1][1], -1.0));
  vec3 dir = transpose(mat3(mapView)) * vd;
  vec3 c = mapCenter.xyz;
  // The slab between the planes y = c.y - T and y = c.y + T (the eye is at the origin).
  float t0, t1;
  if (abs(dir.y) < 1e-5) {
    if (abs(c.y) > T) discard;
    t0 = 0.0;
    t1 = mapScale.w * 4.0;
  } else {
    float ta = (c.y - T) / dir.y;
    float tb = (c.y + T) / dir.y;
    t0 = max(min(ta, tb), 0.0);
    t1 = min(max(ta, tb), t0 + mapScale.w * 4.0);
  }
  if (t1 <= t0) discard;
  float dt = (t1 - t0) / float(STEPS);
  float t = t0 + dt * hash(gl_FragCoord.xy + fract(mapOrigin.w));
  vec3 acc = vec3(0.0);
  for (int i = 0; i < STEPS; i++) {
    vec3 p = t * dir - c;
    vec2 q = vec2(0.5 + p.x / (2.0 * mapScale.w), 0.5 - p.z / (2.0 * mapScale.w));
    if (q.x >= 0.0 && q.y >= 0.0 && q.x <= 1.0 && q.y <= 1.0) {
      vec4 s = texture(territory, q);
      float h = p.y / T;
      float fall = exp(-h * h * 2.2);
      float owned = step(0.02, lum(s.rgb));
      acc += s.rgb * (owned * 0.18 * (1.0 - s.a) + s.a * 1.4) * fall;
    }
    t += dt;
  }
  // Light per unit of the slab's thickness, so looking through more of it is brighter, but softly.
  acc *= dt / (2.0 * T);
  vec3 col = acc / (1.0 + lum(acc) * 1.5);
  outColor = vec4(col * mapShape.y * 0.5, 0.0);
}
