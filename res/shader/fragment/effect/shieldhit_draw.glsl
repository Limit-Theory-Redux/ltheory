#include fragment
#include math
#include draw_block

// A shield taking a hit: localized hexagonal energy patch round the point
// struck (vertex/effect/shieldhit_vert warps the shell organically), drawn
// additively. Only the impacted section lights up — never the whole sphere.
//   drawUser[0]: rgb the shield's colour, w alpha (1 at the hit, 0 gone)
//   drawUser[1]: xyz the ship-local direction from centre to hit (unit),
//                w the hit's age (0 .. 1 over its life)

in vec3 objPos;

#define shieldColor (drawUser[0].xyz)
#define alpha       (drawUser[0].w)
#define hitDir      (drawUser[1].xyz)
#define age         (drawUser[1].w)

// Returns (edgeDist in 0..0.5, cellIdHash in 0..1) for the nearest hex cell
vec2 hexCell(vec2 p) {
  const vec2 s = vec2(1.0, 1.7320508);
  vec4 c = floor(vec4(p, p - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
  vec4 h = vec4(p - c.xy * s, p - (c.zw + 0.5) * s);
  bool useA = dot(h.xy, h.xy) < dot(h.zw, h.zw);
  vec2 q = abs(useA ? h.xy : h.zw);
  vec2 cid = useA ? c.xy : (c.zw + 0.5);
  float edge = 0.5 - max(dot(q, s * 0.5), q.x);
  float id = fract(sin(dot(cid, vec2(127.1, 311.7))) * 43758.5453);
  return vec2(edge, id);
}

void main() {
  vec3 p = normalize(objPos);
  vec3 h = normalize(hitDir);
  float cosA = clamp(dot(p, h), -1.0, 1.0);
  float angle = acos(cosA); // 0 at the hit, PI opposite

  // Hard cutoff outside the impacted patch — never illuminate the whole sphere
  if (angle > 0.85) discard;

  FRAGMENT_CORRECT_DEPTH;

  // Tangent plane around the hit with subtle distortion so the hexes bend
  // organically across the impact
  vec3 t1 = normalize(abs(h.y) < 0.9 ? cross(h, vec3(0.0, 1.0, 0.0)) : cross(h, vec3(1.0, 0.0, 0.0)));
  vec3 t2 = cross(h, t1);
  vec2 uvHex = vec2(dot(p, t1), dot(p, t2));
  vec2 warp = vec2(sin(uvHex.y * 9.0 + age * 5.0), cos(uvHex.x * 9.0 - age * 4.0)) * 0.045;
  vec2 hex = hexCell((uvHex + warp) * 10.5);
  float edge = hex.x;
  float cellId = hex.y;

  // Crisp hex wireframe + subtle per-cell shimmer
  float lines = 1.0 - smoothstep(0.0, 0.075, edge);
  float cellFlicker = 0.55 + 0.45 * sin(cellId * 6.2832 + age * 9.0);

  // Organic per-cell radial cutoff so the patch edge breaks into hex tiles
  float patchRadius = mix(0.56, 0.34, age) + (cellId - 0.5) * 0.14;
  float patchMask = 1.0 - smoothstep(patchRadius * 0.45, patchRadius, angle);

  // Tight impact core + short local ripple ring (stays within the patch)
  float spot = exp(-pow(angle / mix(0.28, 0.16, age), 2.0));
  float front = age * 0.62;
  float ring = exp(-pow((angle - front) / 0.10, 2.0)) * (1.0 - age) * patchMask;

  float fill = (spot * 0.12 + ring * 0.10) * cellFlicker * patchMask;
  float wire = (spot * 0.52 + ring * 0.48) * lines * patchMask;
  float glow = fill + wire;

  vec3 c = shieldColor * glow * alpha * 0.62;
  outColor = vec4(c, 1.0);
}
