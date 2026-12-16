#include fragment
#include fog
#include math
#include noise
#include draw_block

// A shield where it is hit, on a sphere mesh stretched round a hull (vertex/wvp): unseen at rest, it
// shows round each recent hit, and the bubble faintly over a wide region round it (a ship's most of
// its bubble, a station's a part), brightest at its rim, as it fades. Round the hit a hexagonal
// lattice lights up, its cells the same size in metres on every bubble (projected from the bubble's three axes, so it wraps the shell without seams):
// a flash where the shot struck, a ring of lit cell edges spreading out from it and slowing, and sparks
// of energy wandering the cells round it, the cells they cross flickering on, all within a patch round
// the hit that fades out over the hit's second. Drawn additively.
//   drawUser[0]: rgb colour, w brightness (lower with the eye near the bubble and with a hit's patch
//                large on screen: the hits by it, the faint bubble round them by its square)
//   drawUser[1]: xyz the bubble's centre (camera-relative), w seconds (wrapped)
//   drawUser[2..5]: a hit each: xyz direction from the centre (the mesh's axes, in the bubble's half
//                   extents: on the unit sphere it is stretched from), w seconds since, in its life
//                   (>= 1: none)
//   drawUser[6]: xyz the bubble's half extents (along its axes), w a metre (game units)

#define color (drawUser[0].xyz)
#define brightness (drawUser[0].w)
#define center (drawUser[1].xyz)
#define time (drawUser[1].w)
#define extents (drawUser[6].xyz)
#define metre (drawUser[6].w)

// A cell's width across, metres.
#define CELL_M 3.2
// The patch a hit lights, its radius in metres (at most: a share of a small bubble), its flash's, and
// its sparks' (how many, how far each lights round it); and the region of the bubble that shows faintly
// round a hit (metres), and how bright, at its rim, across it and along its lattice.
#define PATCH_M 28.0
#define PATCH_SHARE 0.45
#define FLASH_M 4.0
#define SPARKS 4
#define SPARK_M 4.5
#define BUBBLE_M 120.0
#define BUBBLE_RIM 0.12
#define BUBBLE_FILL 0.012
#define BUBBLE_LATTICE 0.06

// The hexagon a point lies in: xy the point from the cell's centre, zw the cell's id.
vec4 hexCell(vec2 p) {
  const vec2 s = vec2(1.0, 1.7320508);
  vec4 c = floor(vec4(p, p - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
  vec4 h = vec4(p - c.xy * s, p - (c.zw + 0.5) * s);
  return dot(h.xy, h.xy) < dot(h.zw, h.zw) ? vec4(h.xy, c.xy) : vec4(h.zw, c.zw + 0.5);
}

// A point's cell edge: x its line (1 on it, antialiased: never under a pixel and a half wide), y the
// glow round it, z a flicker of its cell's own (0 .. 1), w how well its cells show on screen (1 large
// enough to draw, 0 too small: under a few pixels).
vec4 hexAt(vec2 p) {
  vec4 h = hexCell(p);
  vec2 a = abs(h.xy);
  float d = max(dot(a, vec2(0.5, 0.8660254)), a.x);  // 0.5 on the edge, 0 at the centre
  float toEdge = 0.5 - d;
  float fw = max(fwidth(d), 1e-5);
  float line = 1.0 - smoothstep(0.0, max(0.03, fw * 1.5), toEdge);
  float glow = exp(-toEdge / 0.09);
  float shows = 1.0 - smoothstep(0.06, 0.2, fw);
  float flicker = noise(h.zw + floor(time * 12.0) * 0.37);
  return vec4(line, glow, flicker, shows);
}

void main() {
  vec3 N = normalize(pos - center);
  vec3 V = normalize(eye - pos);
  float rim = pow(clamp(1.0 - abs(dot(N, V)), 0.0, 1.0), 3.0);
  vec3 local = normalize(vertPos);
  // The point on the shell in metres, along the bubble's own axes.
  vec3 p = local * extents / metre;

  // The lattice from the bubble's three axes, each weighted by how squarely the shell faces it.
  vec3 w = pow(abs(local), vec3(4.0));
  w /= (w.x + w.y + w.z);
  vec3 q = p / CELL_M;
  vec4 hx = hexAt(q.yz) * w.x + hexAt(q.zx + 17.0) * w.y + hexAt(q.xy + 31.0) * w.z;
  float line = hx.x * hx.w;
  float halo = hx.y * hx.w;
  float cellFlicker = hx.z;
  float shows = hx.w;

  float patchM = min(PATCH_M, max(extents.x, max(extents.y, extents.z)) / metre * PATCH_SHARE);
  float glow = 0.0;     // light over the shell itself
  float lattice = 0.0;  // light along the cell edges
  float cells = 0.0;    // light filling cells
  float lit = 0.0;      // the faint bubble's light round the hits
  for (int k = 0; k < 4; k++) {
    vec4 hit = drawUser[2 + k];
    float age = hit.w;
    if (age < 1.0) {
      vec3 at = normalize(hit.xyz) * extents / metre;
      // Where on the shell from the hit, in metres along two ways across it there.
      vec3 n = normalize(at);
      vec3 t1 = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
      vec3 t2 = cross(n, t1);
      vec3 d = p - at;
      vec2 uv = vec2(dot(d, t1), dot(d, t2));
      // Straight through from the hit, not across the plane at it: the far side of the bubble is far.
      float r = length(d);
      float fade = 1.0 - age;
      // The bubble round it, faintly.
      lit = max(lit, fade * fade * exp(-r * r / (BUBBLE_M * BUBBLE_M)));
      // The patch: full near the hit, gone at its edge.
      float patch = 1.0 - smoothstep(patchM * 0.45, patchM, r);
      if (patch <= 0.0) continue;
      // Each hit its own: its sparks' paths from where it struck.
      float seed = fract(sin(dot(hit.xyz, vec3(12.9898, 78.233, 37.719))) * 43758.5453);

      // The flash where it struck, a moment long.
      float flash = exp(-r * r / (FLASH_M * FLASH_M)) * pow(fade, 6.0);
      // A ring of lit edges spreading out, slowing as it goes, gone at the patch's edge.
      float front = patchM * 0.85 * (1.0 - (1.0 - age) * (1.0 - age));
      float ring = exp(-pow((r - front) / 2.2, 2.0)) * fade;
      // Sparks wandering round the hit: each sweeps a loop of its own, out and back, lighting the
      // cells it crosses.
      float spark = 0.0;
      for (int i = 0; i < SPARKS; i++) {
        float fi = float(i);
        float a = seed * 6.2832 + fi * 1.5708 + age * (2.5 + fi * 0.7) * (mod(fi, 2.0) < 0.5 ? 1.0 : -1.0);
        float reach = patchM * (0.25 + 0.4 * sin(age * 3.1416 * (0.8 + 0.3 * fract(seed * 7.0 + fi))));
        vec2 sp = vec2(cos(a), sin(a)) * reach;
        vec2 ds = uv - sp;
        spark += exp(-dot(ds, ds) / (SPARK_M * SPARK_M));
      }
      spark *= fade * smoothstep(0.0, 0.08, age);

      glow += flash * 2.4 + ring * 0.25;
      // The cells near the hit stay lit a little as it fades.
      float near = (1.0 - smoothstep(0.0, patchM * 0.6, r)) * fade;
      lattice += (ring * 2.4 + spark * (2.2 + step(0.6, cellFlicker) * 1.2) + near * 0.35) * patch;
      cells += flash * 0.8 + spark * step(0.72, cellFlicker) * 0.5 * patch;
    }
  }
  vec3 white = mix(color, vec3(1.0), 0.5);
  // The bubble round the hits, faintly: a glow brightest where the shell turns away, and a trace of
  // its lattice, so a hit reads as on the shell and not in the air.
  lit *= brightness;
  glow += lit * (rim * BUBBLE_RIM + BUBBLE_FILL);
  lattice += lit * (BUBBLE_LATTICE + rim * BUBBLE_LATTICE * 3.0);
  vec3 c = color * glow
    + white * line * lattice
    + color * halo * lattice * 0.35
    + color * cells * shows
    // Cells too small to draw: their light, evened out.
    + color * (1.0 - shows) * lattice * 0.18;
  outColor = vec4(applyFogLight(clamp(c * 0.6 * brightness, 0.0, 64.0), pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
