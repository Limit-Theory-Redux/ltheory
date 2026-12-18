#include fragment
#include math
#include draw_block

// A shield taking a hit: a sphere round the ship (vertex/wvp, a unit
// icosphere scaled to the shield), drawn additively. Hexagonal cells light
// up round the point struck, a ripple spreads from it over the shield and
// everything fades as the hit ages; the shield's edge glows faintly where it
// is seen side on.
//   drawUser[0]: rgb the shield's colour, w alpha (1 at the hit, 0 gone)
//   drawUser[1]: xyz the direction from the centre to the hit (unit), w the
//                hit's age (0 .. 1 over its life)

in vec3 objPos;

#define shieldColor (drawUser[0].xyz)
#define alpha (drawUser[0].w)
#define hitDir (drawUser[1].xyz)
#define age (drawUser[1].w)

// Distance to the nearest hexagon's edge (0 on an edge, 0.5 at its centre)
float hexEdge(vec2 p) {
  const vec2 s = vec2(1.0, 1.7320508);
  vec4 c = floor(vec4(p, p - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
  vec4 h = vec4(p - c.xy * s, p - (c.zw + 0.5) * s);
  vec2 q = dot(h.xy, h.xy) < dot(h.zw, h.zw) ? h.xy : h.zw;
  q = abs(q);
  return 0.5 - max(dot(q, s * 0.5), q.x);
}

void main() {
  vec3 p = normalize(objPos);
  vec3 h = normalize(hitDir);
  float cosA = clamp(dot(p, h), -1.0, 1.0);
  float angle = acos(cosA); // 0 at the hit, PI opposite

  // The hexagons in the plane round the hit
  vec3 t1 = normalize(abs(h.y) < 0.9 ? cross(h, vec3(0.0, 1.0, 0.0)) : cross(h, vec3(1.0, 0.0, 0.0)));
  vec3 t2 = cross(h, t1);
  vec2 q = vec2(dot(p, t1), dot(p, t2)) * 7.0;
  float edge = hexEdge(q);
  float lines = 1.0 - smoothstep(0.0, 0.06, edge);

  // Bright round the hit, shrinking as it ages
  float spot = exp(-pow(angle / mix(0.55, 0.25, age), 2.0));
  // The ripple: a ring travelling out over the shield
  float front = age * 2.2;
  float ring = exp(-pow((angle - front) / 0.18, 2.0)) * (1.0 - age);

  float glow = spot * (0.35 + 0.9 * lines) + ring * (0.25 + 0.6 * lines);
  // The shield's rim, faint, only while it is struck
  vec3 V = normalize(pos);
  float rim = pow(1.0 - abs(dot(normalize(normal), V)), 3.0) * 0.25;
  glow += rim * (1.0 - age);

  vec3 c = shieldColor * glow * alpha * 1.6;
  outColor = vec4(c, 1.0);
}
