#include fragment
#include fog
#include math
#include lattice_noise
#include draw_block

// A shield where it is hit, on a sphere mesh stretched round a hull (vertex/wvp): unseen at rest, it
// shows round each recent hit, and the bubble faintly over a wide region round it (a ship's most of
// its bubble, a station's a part), brightest at its rim, as it fades. Round the hit a hexagonal
// lattice lights up, its cells the same size in metres on every bubble (each part of the shell takes
// the lattice of the axis it faces, so it wraps the shell): a flash where the shot struck, a wave
// running out from it cell by cell, each flaring up whole as it passes and dying down at its own
// pace, and sparks of energy wandering the cell edges, all within a patch round the hit that fades
// out over the hit's second. The panels round it, large groups of cells, take up the rest, faintly
// and one after another. A harder hit lights a larger patch.
// The hit that breaks the shield overloads the whole of it: it stands out all round, and its panels
// fail one after another from there to the far side, each with a flash and its cells in quick
// succession. It is a field, not matter: nothing is left of it to fly.
// Under the travel drive the gas the ship runs into strikes it all the time: its cells glow where they
// meet the gas squarely, at the bow, in slow waves that run back along the flanks and die down; the
// grains of dust in it glance off as white glints streaking toward the tail.
// Drawn additively. Where no
// hit's light reaches, the pixel is left before any of the lattice is worked out.
//   drawUser[0]: rgb colour, w brightness (lower with the eye near the bubble and with a hit's patch
//                large on screen: the hits by it, the faint bubble round them by its square)
//   drawUser[1]: xyz the bubble's centre (camera-relative), w seconds (wrapped)
//   drawUser[2..5]: a hit each: xyz direction from the centre (the mesh's axes, in the bubble's half
//                   extents: on the unit sphere it is stretched from), as long as the hit is strong (1 a
//                   ship's gun's), w seconds since, in its life (>= 1: none; 2 and up: where and when
//                   the shield broke, 2 past its share, as long as its breaking is bright; 4: the
//                   gas a drive runs into, x how strongly it strikes)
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
// How bright the gas a drive runs into makes it.
#define SWEPT_LIGHT 0.35
#define GLINT_LIGHT 1.6

// A breaking shield's panel: its width, of the bubble's largest half extent, so a bubble of any size
// breaks into as many. Round a hit it is no wider than PANEL_M metres, and the wave reaches the panels
// as far as LOAD_M metres off in the life of a hit of force 1.
#define PANEL_SHARE 0.2
#define PANEL_M 14.0
#define LOAD_M 90.0

// Lattices whose share of a point is under this are left out: most of the shell shows just one.
#define LEAST_SHARE 0.03
// Light too faint to see: the pixel is left.
#define LEAST_LIGHT 0.002

// Where the shield broke (on the unit sphere), how far through its failing it is (under 0: it holds)
// and how bright.
vec3 breakAt;
float breaking = -1.0;
float breakBright = 0.0;
// How strongly the gas a drive runs into strikes it (0: none).
float swept = 0.0;

// The grains glancing off it at `at` (metres, from the middle), a pixel there `px` metres wide: short
// white streaks, each on a line of its own from the bow to the tail.
#define GLINT_LINES 72.0
float glintsAt(vec3 at, float px) {
  vec2 round_ = at.xy / (extents.xy / metre);
  float a = (atan(round_.y, round_.x) / TAU + 0.5) * GLINT_LINES;
  int line = int(floor(a));
  float across = length(at.xy) * TAU / GLINT_LINES;  // a line's width of the shell, metres
  float own = latticeValue(ivec3(line, 1, 0), 0x2d4fu), pace = 45.0 + 60.0 * own;
  float lengthM = max3(extents.x, extents.y, extents.z) / metre;
  float apart = 1.6 * lengthM;                       // metres between a line's grains
  float s = (at.z - time * pace) / apart + own * 17.0;
  float n = floor(s);
  float there = step(0.62, latticeValue(ivec3(line, int(n), 1), 0x2d4fu));
  float side = 0.25 + 0.5 * latticeValue(ivec3(line, int(n), 2), 0x2d4fu);
  float d = abs(fract(a) - side) * across, w = max(0.05, 0.7 * px);
  // As long as it flies while the eye holds a picture, brightest at its head.
  float behind = (1.0 - fract(s)) * apart, len = pace * 0.05;
  return there * exp(-d * d / (w * w)) * min(1.0, 0.16 / w) * smoothstep(len, 0.0, behind) * smoothstep(0.0, 0.15 * len, behind);
}

// How bright a place `at` (metres, from the middle) glows with that gas, `own` a cell's own chance: most where
// the shell faces the way it flies.
float struckAt(vec3 at, float own) {
  vec3 n = normalize(at / (extents * extents));
  float bow = clamp(-n.z, 0.0, 1.0);
  float wave = valueNoise1(at.z / 16.0 - time * 1.4 + own * 1.5, 0, 0x6b1du);
  return (bow * bow + 0.10 * smoothstep(-0.9, 0.2, -n.z)) * (0.25 + 0.75 * wave);
}

// A failing shield's cell at `at` (on the unit sphere), `own` its own chance: x its flash as it goes, y 1
// while it holds.
vec2 failing(vec3 at, float own) {
  float far = acos(clamp(dot(at, breakAt), -1.0, 1.0)) / PI;
  float since = breaking - (0.04 + 0.62 * far + 0.18 * own);
  return since < 0.0 ? vec2(0.35 * smoothstep(-0.12, 0.0, since), 1.0) : vec2(exp(-since * 24.0), 0.0);
}

// The hexagon a point lies in: xy the point from the cell's centre, zw the cell's id.
vec4 hexCell(vec2 p) {
  const vec2 s = vec2(1.0, 1.7320508);
  vec4 c = floor(vec4(p, p - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
  vec4 h = vec4(p - c.xy * s, p - (c.zw + 0.5) * s);
  return dot(h.xy, h.xy) < dot(h.zw, h.zw) ? vec4(h.xy, c.xy) : vec4(h.zw, c.zw + 0.5);
}

// How far (metres) from where it struck a hit is felt, which one of force 1 is as far as `atOne`: a heavier hit
// (its force is its direction's length) spreads wider.
float reachOf(vec4 hit, float atOne) { return atOne * length(hit.xyz); }

// How far a hit's first ripple has run `age` into its life, in a patch `reach` metres wide.
float rippleFront(float age, float reach) { return reach * 1.3 * age; }

// The wave a hit sends out, `r` metres from it: a crest and its wake.
float crest(float r, float age, float reach) {
  float behind = (rippleFront(age, reach) - r) / 5.2;
  return behind < 0.0 ? pow2(max(1.0 + behind, 0.0)) : exp(-behind * 1.4);
}

// How far the hits load a panel whose middle is at `middle` (metres), `own` its own chance.
float panelLoad(vec3 middle, float own) {
  float load = 0.0;
  for (int k = 0; k < 4; k++) {
    vec4 hit = drawUser[2 + k];
    if (hit.w >= 1.0) continue;
    float r = length(middle - normalize(hit.xyz) * extents / metre);
    float reach = reachOf(hit, LOAD_M);
    float passed = reach * hit.w - r - 10.0 * own;
    if (passed <= 0.0 || r >= reach) continue;
    load += smoothstep(0.0, 6.0, passed) * exp(-passed / mix(14.0, 40.0, own)) * pow2(1.0 - r / reach)
          * (1.0 - hit.w) * min(length(hit.xyz), 1.5);
  }
  return load;
}

// Sparks wandering round a hit `age` into its life, each on a loop of its own, out and back: their light
// `uv` metres along the shell from it.
float sparksAt(vec2 uv, float age, float seed, float patchM) {
  float light = 0.0;
  for (int i = 0; i < SPARKS; i++) {
    float fi = float(i);
    float a = seed * 6.2832 + fi * 1.5708 + age * (2.5 + fi * 0.7) * (i % 2 == 0 ? 1.0 : -1.0);
    float reach = patchM * (0.25 + 0.4 * sin(age * 3.1416 * (0.8 + 0.3 * fract(seed * 7.0 + fi))));
    vec2 ds = uv - vec2(cos(a), sin(a)) * reach;
    light += exp(-dot(ds, ds) / (SPARK_M * SPARK_M));
  }
  return light * (1.0 - age) * smoothstep(0.0, 0.08, age);
}

void main() {
  vec3 local = normalize(vertPos);
  // The point on the shell in metres, along the bubble's own axes.
  vec3 p = local * extents / metre;
  // A pixel on the shell, in cells.
  float pixel = max(length(fwidth(p)) * 0.7 / CELL_M, 1e-5);
  float patchM = min(PATCH_M, max3(extents.x, extents.y, extents.z) / metre * PATCH_SHARE);

  float glow = 0.0;    // light over the shell itself
  float faint = 0.0;   // the faint bubble's light round the hits
  float sparks = 0.0;
  float ring = 0.0;    // the wave's front
  float near = 0.0;    // the cells near a hit stay lit a little as it fades
  bool close = false;  // within a hit's patch
  for (int k = 0; k < 4; k++) {
    vec4 hit = drawUser[2 + k];
    float age = hit.w;
    if (age >= 4.0) swept = hit.x;
    else if (age >= 2.0) {
      breakAt = normalize(hit.xyz);
      breaking = age - 2.0;
      breakBright = length(hit.xyz);
    }
    if (age >= 1.0) continue;
    float force = length(hit.xyz);
    // Straight through from the hit, not across the shell: the far side of the bubble is far.
    vec3 at = normalize(hit.xyz) * extents / metre;
    vec3 d = p - at;
    float r = length(d);
    float fade = 1.0 - age;
    faint = max(faint, fade * fade * exp(-r * r / (BUBBLE_M * BUBBLE_M)));
    float reach = reachOf(hit, patchM);
    if (r >= reach) continue;
    close = true;
    float patch = 1.0 - smoothstep(reach * 0.45, reach, r);
    // Where on the shell from the hit, in metres along two ways across it there.
    vec3 n = normalize(at);
    vec3 t1 = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
    // Each hit its own: its sparks' paths from where it struck.
    float seed = fract(dot(hit.xyz, vec3(12.9898, 78.233, 37.719)) * 4.3758);
    sparks += sparksAt(vec2(dot(d, t1), dot(d, cross(n, t1))), age, seed, reach) * patch;
    // The flash where it struck, a moment long, and the wave's own thin light on the shell.
    glow += exp(-r * r / (FLASH_M * FLASH_M * force)) * pow(fade, 6.0) * 2.4;
    ring += crest(r, age, reach) * fade * patch;
    near += (1.0 - smoothstep(0.0, reach * 0.6, r)) * fade * patch;
  }
  glow += ring * 0.05;
  faint *= brightness;
  bool broken = breaking >= 0.0;
  bool sweeps = swept > 0.0;
  if (!close && !broken && !sweeps && faint < LEAST_LIGHT) discard;

  vec3 N = normalize(pos - center);
  vec3 V = normalize(eye - pos);
  float rim = pow3(clamp(1.0 - abs(dot(N, V)), 0.0, 1.0));

  // How well the cells show on screen: 1 large enough to draw, 0 too small (under a few pixels).
  float shows = 1.0 - smoothstep(0.06, 0.2, pixel);
  float along = ring * 0.5 + sparks * 2.4 + near * 0.35;  // light along the cell edges
  float line = 0.0, halo = 0.0, cells = 0.0, wave = 0.0;
  float held = 0.0, gone = 0.0;  // a breaking shield's cells: those that hold, those that flash
  float struck = 0.0;  // the light of the gas that strikes it
  float whole = 0.0, burst = 0.0;  // its panels, likewise
  float loaded = 0.0;  // the panels a hit loads
  bool loads = !broken && faint >= LEAST_LIGHT;
  if (sweeps) struck = struckAt(p, 0.5) * (0.10 + 0.5 * rim + 0.25 * (1.0 - shows));
  if (shows > 0.0 || broken || loads) {
    float panelM = PANEL_SHARE * max3(extents.x, extents.y, extents.z) / metre;
    if (!broken) panelM = min(panelM, PANEL_M);
    float pixelP = pixel * CELL_M / panelM;  // a pixel, in panels
    vec3 share = local * local;
    share *= share;
    share *= share;
    share /= (share.x + share.y + share.z);
    for (int k = 0; k < 3; k++) {
      float w = share[k];
      if (w < LEAST_SHARE) continue;
      // The lattice across axis k.
      int a = (k + 1) % 3, b = (k + 2) % 3;
      float panelOwn = 0.0;
      if (broken || loads) {
        vec4 g = hexCell(vec2(p[a], p[b]) / panelM + 5.0 * float(k));
        vec2 e = abs(g.xy);
        float toSeam = 0.5 - max(dot(e, vec2(0.5, 0.8660254)), e.x);
        float seam = 1.0 - smoothstep(0.0, max(0.02, pixelP * 1.5), toSeam);
        vec3 middle = p;
        middle[a] -= g.x * panelM;
        middle[b] -= g.y * panelM;
        panelOwn = latticeValue(ivec3(ivec2(floor(g.zw * 2.0)), k + 3), 0x3a91u);
        if (broken) {
          vec2 fail = failing(normalize(middle * metre / extents), panelOwn);
          burst += w * fail.x * (0.45 + 0.55 * exp(-toSeam / 0.12) + seam);
          whole += w * fail.y * (0.08 + 0.1 * panelOwn + 0.12 * exp(-toSeam / 0.1) + 0.5 * seam);
        } else {
          loaded += w * panelLoad(middle, panelOwn) * (0.10 + 0.35 * exp(-toSeam / 0.12) + 0.8 * seam);
        }
      }
      if (shows <= 0.0) continue;
      vec4 h = hexCell(vec2(p[a], p[b]) / CELL_M + 17.0 * float(k));
      vec2 q = abs(h.xy);
      // From the cell's edge, in cells; a line never under a pixel and a half wide.
      float toEdge = 0.5 - max(dot(q, vec2(0.5, 0.8660254)), q.x);
      float edge = 1.0 - smoothstep(0.0, max(0.03, pixel * 1.5), toEdge);
      line += w * edge;
      halo += w * exp(-toEdge / 0.09);
      if (!close && !broken && !sweeps) continue;
      // The cell's centre: the wave lights a cell whole, when it gets there.
      vec3 centre = p;
      centre[a] -= h.x * CELL_M;
      centre[b] -= h.y * CELL_M;
      ivec3 id = ivec3(ivec2(floor(h.zw * 2.0)), k);
      float own = latticeValue(id, 0x3a91u);
      if (broken) {
        vec2 fail = failing(normalize(centre * metre / extents), mix(panelOwn, own, 0.3));
        gone += w * fail.x * (edge * 1.5 + 0.35 + 0.65 * exp(-toEdge / 0.18));
        float buzz = 0.4 + 0.6 * latticeValue(id + ivec3(0, 0, 3 * int(time * 16.0)), 0x77u);
        held += w * fail.y * (edge * 0.8 + 0.25 * exp(-toEdge / 0.12)) * buzz;
      }
      if (sweeps) struck += w * shows * struckAt(centre, own) * (0.9 * edge + 0.35 * exp(-toEdge / 0.14) * own);
      if (!close) continue;
      float flicker = latticeValue(id + ivec3(0, 0, 3 * int(time * 12.0)), 0x51c7u);
      float lit = 0.0;
      for (int j = 0; j < 4; j++) {
        vec4 hit = drawUser[2 + j];
        if (hit.w >= 1.0) continue;
        float r = length(centre - normalize(hit.xyz) * extents / metre);
        float reach = reachOf(hit, patchM);
        if (r >= reach) continue;
        float fade = 1.0 - hit.w;
        float passed = rippleFront(hit.w, reach) - r + 1.5;
        lit += smoothstep(0.0, 2.5, passed) * exp(-max(passed, 0.0) / mix(1.5, 6.0, own)) * fade
             * (1.0 - smoothstep(reach * 0.45, reach, r));
      }
      wave += w * lit;
      // The cell's face: brighter towards its edge, some catching the sparks.
      cells += w * (lit * (0.25 + 0.75 * own) * exp(-toEdge / 0.22) * 0.9 + sparks * step(0.7, flicker) * 0.4);
    }
  }
  along += wave * 0.5;
  // Its panels carry the breaking at any distance; its cells, where they are large enough, fill them.
  gone = burst * mix(1.0, 0.45, shows) + gone * 0.7 * shows;
  held = whole * mix(1.0, 0.7, shows) + held * 0.7 * shows;

  vec3 white = mix(color, vec3(1.0), 0.5);
  // The bubble round the hits, faintly: a glow brightest where the shell turns away, and a trace of
  // its lattice, so a hit reads as on the shell and not in the air.
  glow += faint * (rim * BUBBLE_RIM + BUBBLE_FILL);
  along += faint * (BUBBLE_LATTICE + rim * BUBBLE_LATTICE * 3.0);
  vec3 c = color * glow
    + (white * line * along + color * (halo * along * 0.35 + cells)) * shows
    + color * (loaded * 0.95 * brightness)
    // Cells too small to draw: their light, evened out.
    + color * (1.0 - shows) * (ring * 1.6 + sparks * 2.4 + near * 0.35 + faint * BUBBLE_LATTICE) * 0.18;
  c *= brightness;
  c += (mix(color, vec3(1.0), 0.22) * (gone * 1.7) + color * (held * (0.3 + 1.1 * rim))) * breakBright;
  if (sweeps) c += (white * (struck * SWEPT_LIGHT) + vec3(0.9, 1.0, 1.1) * (glintsAt(p, pixel * CELL_M) * GLINT_LIGHT)) * swept;
  outColor = vec4(applyFogLight(clamp(c * 0.6, 0.0, 64.0), pos), 1.0);
}
