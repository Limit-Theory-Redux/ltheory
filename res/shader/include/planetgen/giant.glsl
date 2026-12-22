#ifndef include_planetgen_giant
#define include_planetgen_giant

/* -- Planet generator: giants' storms ----------------------------------------------
   A storm is one vec3: the direction of its centre times its radius (0: no
   storm). The bake paints it (gen/planetbake) and the material turns it
   (material/planetbaked), so both find it with these.
----------------------------------------------------------------------------- */

// Storms are ovals, longer along the bands than across them
const float kStormStretch = 1.7;

// How far `p` (unit) is from the storm's centre, in its radii (1 its edge;
// 9 far off, or no storm)
float pgStormDist(vec3 p, vec3 storm) {
  float r = length(storm);
  if (r <= 0.0 || dot(p, storm) <= 0.0) return 9.0;
  vec3 c = storm / r;
  vec3 e = normalize(cross(vec3(0, 1, 0), c));
  return length(vec2(dot(p, e) / kStormStretch, dot(p, cross(c, e)))) / r;
}

// `p` turned about the storm by `angle`, along its oval, dying out past its edge
vec3 pgStormTurn(vec3 p, vec3 storm, float angle) {
  float d = pgStormDist(p, storm);
  if (d >= 1.6) return p;
  float r = length(storm);
  vec3 c = storm / r;
  vec3 e = normalize(cross(vec3(0, 1, 0), c));
  vec3 u = cross(c, e);
  vec2 q = vec2(dot(p, e) / kStormStretch, dot(p, u));
  float a = angle * (1.0 - smoothstep(0.5, 1.6, d));
  float ca = cos(a), sa = sin(a);
  vec2 k = vec2(ca * q.x - sa * q.y, sa * q.x + ca * q.y) - q;
  return normalize(p + e * k.x * kStormStretch + u * k.y);
}

#endif
