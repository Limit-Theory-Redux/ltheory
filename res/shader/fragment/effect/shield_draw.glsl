#include fragment
#include fog
#include math
#include noise
#include draw_block

// A shield bubble lit by hits, on a sphere mesh stretched round a hull (vertex/wvp): a faint rim
// brighter toward the edges, a hot spot where each recent hit struck and a ring spreading from it,
// all fading out a moment after the last hit. A hexagonal lattice lies over the bubble (projected
// from its three axes, so it wraps the shell without seams): it shows only where the shield is
// working, its cell edges flaring as a ring passes and the cells near a hit flickering one by one.
// Drawn additively.
//   drawUser[0]: rgb colour, w overall strength (0 .. 1, falls after the last hit)
//   drawUser[1]: xyz the bubble's centre (camera-relative), w seconds (wrapped)
//   drawUser[2..5]: a hit each: xyz direction from the centre (the mesh's axes), w seconds since (>= 1: none)

#define color (drawUser[0].xyz)
#define strength (drawUser[0].w)
#define center (drawUser[1].xyz)
#define time (drawUser[1].w)

// Cells across the unit bubble.
#define HEX_DENSITY 9.0

// The hexagon a point lies in: xy the point from the cell's centre, zw the cell's id.
vec4 hexCell(vec2 p) {
  const vec2 s = vec2(1.0, 1.7320508);
  vec4 c = floor(vec4(p, p - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
  vec4 h = vec4(p - c.xy * s, p - (c.zw + 0.5) * s);
  return dot(h.xy, h.xy) < dot(h.zw, h.zw) ? vec4(h.xy, c.xy) : vec4(h.zw, c.zw + 0.5);
}

// How near a point is to its cell's edge (1 on it, 0 inside) and a flicker of its cell's own.
vec2 hexAt(vec2 p) {
  vec4 h = hexCell(p);
  vec2 a = abs(h.xy);
  float d = max(dot(a, vec2(0.5, 0.8660254)), a.x);  // 0.5 on the edge
  float edge = smoothstep(0.40, 0.5, d);
  float flicker = noise(h.zw + floor(time * 12.0) * 0.37);
  return vec2(edge, flicker);
}

void main() {
  vec3 N = normalize(pos - center);
  vec3 V = normalize(eye - pos);
  float rim = pow(1.0 - abs(dot(N, V)), 3.0);
  vec3 local = normalize(vertPos);

  // The lattice from the bubble's three axes, each weighted by how squarely the shell faces it.
  vec3 w = pow(abs(local), vec3(4.0));
  w /= (w.x + w.y + w.z);
  vec3 q = local * HEX_DENSITY;
  vec2 hx = hexAt(q.yz) * w.x + hexAt(q.zx + 17.0) * w.y + hexAt(q.xy + 31.0) * w.z;
  float edge = hx.x;
  float cellFlicker = hx.y;

  float glow = rim * 0.15;
  float lattice = rim * 0.12;  // the grid always shows faintly at the rim while lit
  for (int k = 0; k < 4; k++) {
    vec4 hit = drawUser[2 + k];
    float age = hit.w;
    if (age < 1.0) {
      float angle = acos(clamp(dot(local, normalize(hit.xyz)), -1.0, 1.0));
      float fade = 1.0 - age;
      float spot = exp(-angle * angle / 0.04) * fade * fade;
      float front = age * 2.2;
      float ring = exp(-pow((angle - front) / 0.12, 2.0)) * fade;
      // Behind the ring the cells it passed glow on a little; near the hit they flicker on and off.
      float wake = smoothstep(front, front - 0.6, angle) * fade * 0.35;
      float near = exp(-angle * angle / 0.25) * fade;
      glow += spot * 2.0 + ring * 0.6;
      lattice += ring * 2.2 + wake + near * step(0.55, cellFlicker) * 0.9;
    }
  }
  vec3 c = color * glow + mix(color, vec3(1.0), 0.35) * edge * lattice;
  outColor = vec4(applyFogLight(c * strength * 0.6, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
