#include fragment
#include math
#include lattice_noise
#include travel_palette
#include draw_block

/* -- A drive's path ------------------------------------------------------------------
   The faint gas a ship leaves along the line it flew under its travel drive
   (DriveTraceSystem), drawn additively by TravelSheathSystem on the ribbon of
   vertex/billboard/drive_path.glsl: soft across, the structure of space there
   lit up along it (lattice noise anchored to the world, so a place always
   shows the same filaments), glowing in the drive's colours, brighter and in
   the nebula's colour where it runs through a nebula cloud. It behaves as gas
   in vacuum would: nothing blows it about; it expands outward from the path at
   a steady speed (wider in proportion to its age, its filaments swelling), and
   the eddies the ship stirred up, a few scattered along it, wind the gas into
   spirals, turning ever slower as their gas spreads out, while it erodes into
   ever sparser wisps and fades out.

   drawUser[0]: xy its reach back and on (vertex stage), z its half width,
                w its strength
   drawUser[1]: x its age at its back end, y at its far end (0 fresh .. 1 gone),
                z, w how far in from its back and far ends it tapers (uv.y)
   drawUser[2]: xyz the space cell the eye is in (integers), w a cell's size
   drawUser[3]: xyz the eye's place inside that cell (cells), w seconds (wrapped)
   drawUser[4..6]: the nebula at its back end, middle and far end: rgb its
                colour times its density, w its density
----------------------------------------------------------------------------- */

#define strength (drawUser[0].w)
#define ageBack (drawUser[1].x)
#define ageOn (drawUser[1].y)
#define taperBack (drawUser[1].z)
#define taperOn (drawUser[1].w)
#define cellBase (drawUser[2].xyz)
#define cellSize (drawUser[2].w)
#define eyeFrac (drawUser[3].xyz)
#define time (drawUser[3].w)

// How much wider the ribbon is than the gas's usual width, so its swells stay on it.
const float WIDTH_ROOM = 1.5;

// How much brighter a path is seen straight down its length (the gas looked through).
const float ALONG_MAX = 1.0;

// How far, in all, the eddies turn over the gas's life (radians at their hearts).
const float WIND = 12.0;
// The size of the cells the eddies are scattered over (space cells), and how wide one is (of a cell).
const float EDDY_CELL = 16.0;
const float EDDY_RADIUS = 0.35;

// Value noise as lattice_noise's `valueNoise3`, smoothed with the quintic (its slope and curve both
// continuous across the cells), so no grid shows in the gas.
float smoothNoise(ivec3 base, vec3 q, uint salt) {
  vec3 fl = floor(q);
  vec3 f = q - fl;
  f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  ivec3 c = base + ivec3(fl);
  float a = mix(latticeValue(c, salt), latticeValue(c + ivec3(1, 0, 0), salt), f.x);
  float b = mix(latticeValue(c + ivec3(0, 1, 0), salt), latticeValue(c + ivec3(1, 1, 0), salt), f.x);
  float d = mix(latticeValue(c + ivec3(0, 0, 1), salt), latticeValue(c + ivec3(1, 0, 1), salt), f.x);
  float e = mix(latticeValue(c + ivec3(0, 1, 1), salt), latticeValue(c + ivec3(1, 1, 1), salt), f.x);
  return mix(mix(a, b, f.y), mix(d, e, f.y), f.z);
}

// `p` turned about the unit axis `a` by `t` radians.
vec3 rotateAbout(vec3 p, vec3 a, float t) {
  float c = cos(t), s = sin(t);
  return p * c + cross(a, p) * s + a * dot(a, p) * (1.0 - c);
}

// How far the eddies near `q` (space cells, from the lattice cell `base`) have carried the gas there:
// a few cells of `EDDY_CELL` hold an eddy each, at a place, about an axis and with a spin of its own,
// turning the gas round it by `wind` at its heart and less further out, so it winds into a spiral.
vec3 vortices(ivec3 base, vec3 q, float wind) {
  vec3 fq = floor(q);
  ivec3 bi = base + ivec3(fq);
  ivec3 vc = ivec3(floor(vec3(bi) / EDDY_CELL));
  vec3 local = (vec3(bi - vc * int(EDDY_CELL)) + (q - fq)) / EDDY_CELL;
  ivec3 o0 = ivec3(step(vec3(0.5), local)) - 1;
  vec3 moved = vec3(0.0);
  for (int i = 0; i < 8; i++) {
    ivec3 o = o0 + ivec3(i & 1, (i >> 1) & 1, (i >> 2) & 1);
    ivec3 c = vc + o;
    float h = latticeValue(c, 0x11d3u);
    if (h > 0.55) continue;
    vec3 centre = vec3(o) + 0.2 + 0.6 * vec3(latticeValue(c, 0x2a41u), latticeValue(c, 0x3b57u), latticeValue(c, 0x4c69u));
    vec3 axis = normalize(vec3(latticeValue(c, 0x5d7bu), latticeValue(c, 0x6e8du), latticeValue(c, 0x7f9fu)) - 0.5 + 1e-3);
    vec3 d = local - centre;
    float spin = (h < 0.27 ? 1.0 : -1.0) * (0.6 + 1.4 * fract(h * 7.31));
    float t = wind * spin * exp(-dot(d, d) / (EDDY_RADIUS * EDDY_RADIUS));
    moved += rotateAbout(d, axis, -t) - d;
  }
  return moved * EDDY_CELL;
}

void main() {
  // The ribbon reaches from beside the eye far out along the path: its depth is worked out here,
  // per pixel, or the corners' depths drawn across it would cut it off.
  FRAGMENT_CORRECT_DEPTH;
  float s = uv.y * 0.5 + 0.5;
  float age = mix(ageBack, ageOn, s);
  if (age >= 1.0) discard;
  // Expanding at a steady speed: as wide as its age says (uv.x spans the widest).
  float maxAge = max(ageBack, ageOn);
  float width = (1.0 + 2.5 * age) / (1.0 + 2.5 * maxAge);
  // Its ends: the path's own taper in, or the soft end of the stretch drawn.
  float ends = smoothstep(0.0, taperBack, s) * smoothstep(0.0, taperOn, 1.0 - s);

  // The structure of space: value noise in three scales, the lattice anchored to the world, each
  // scale giving way to its mean once its cells are smaller than a pixel (no grain far off). The
  // gas expands from the path's axis, so it is sampled that much nearer the axis: its filaments
  // and clumps swell as it ages.
  float expand = 1.0 + 2.5 * age;
  vec3 fromAxis = uv.x * drawUser[0].z * normalize(normal);
  vec3 q = eyeFrac + (pos - fromAxis * (1.0 - 1.0 / expand)) / cellSize;
  ivec3 base = ivec3(cellBase);
  float px = length(fwidth(q));
  float k1 = 1.0 - smoothstep(0.25, 0.6, px);
  float k2 = 1.0 - smoothstep(0.25, 0.6, px * 3.0);
  float k3 = 1.0 - smoothstep(0.25, 0.6, px * 9.0);
  float k4 = 1.0 - smoothstep(0.25, 0.6, px * 23.0);
  // The eddies the ship stirred up wind the gas into spirals: their spin falls with the square of
  // how far the gas has spread, so each turns `wind` (its integral over the gas's life) and settles.
  float wind = WIND * age / expand;
  q += vortices(base, q, wind);
  // Two layers of warp, a broad one and a finer one, so the gas runs in filaments, not blobs.
  vec3 warp = vec3(smoothNoise(base, q * 0.5, 0x1b2du), smoothNoise(base, q * 0.5 + 31.0, 0x4e6fu),
                   smoothNoise(base, q * 0.5 + 57.0, 0x83a1u)) - 0.5;
  vec3 w = q + warp * 0.9;
  vec3 fine = vec3(smoothNoise(base * 3, w * 3.0 + 11.0, 0x2f5bu), smoothNoise(base * 3, w * 3.0 + 43.0, 0x61d7u),
                   smoothNoise(base * 3, w * 3.0 + 77.0, 0x9a3fu)) - 0.5;
  w += fine * 0.25 * k2;
  float n = 0.5 * mix(0.5, smoothNoise(base, w, 0x5a17u), k1)
          + 0.27 * mix(0.5, smoothNoise(base * 3, w * 3.0, 0x2e91u), k2)
          + 0.15 * mix(0.5, smoothNoise(base * 9, w * 9.0, 0x91c3u), k3)
          + 0.08 * mix(0.5, smoothNoise(base * 23, w * 23.0, 0x4d27u), k4);
  // Wisps with gaps between them, gathered in clumps of brighter gas.
  // Eroding as it ages: ever fewer, thinner wisps.
  // Its outline is no straight band: it swells and narrows along it (the structure of space there;
  // the ribbon has room for it, `WIDTH_ROOM`), and toward its edges only its densest wisps are left,
  // so they fray rather than end. Soft across, reaching nothing at the ribbon's sides.
  float swell = 0.65 + 0.7 * smoothNoise(base, q * 0.12, 0x58e3u);
  float across = uv.x * WIDTH_ROOM / (width * swell);
  float edge = min(across * across, 1.0);
  float side = clamp(1.0 - uv.x * uv.x, 0.0, 1.0);
  float profile = exp(-2.2 * across * across) * side * side;
  float wisps = smoothstep(0.35 + 0.18 * age + 0.22 * edge, 0.85 + 0.08 * age + 0.12 * edge, n);
  float clumps = smoothstep(0.3, 0.75, smoothNoise(base, q * 0.3, 0x6d19u));
  float gas = wisps * (0.35 + 0.65 * clumps);
  float core = smoothstep(0.72, 0.9, n) * clumps;
  // Its hue drifts slowly along it: broad patches blending into each other.
  float h = clamp(smoothNoise(base, q * 0.45, 0x7c3bu) * 1.3 - 0.15, 0.0, 0.999) * 5.0;
  float hi = floor(h);
  vec3 hue = mix(travelColor((hi + 0.5) / 6.0), travelColor((min(hi + 1.0, 5.0) + 0.5) / 6.0), smoothstep(0.0, 1.0, h - hi));

  // The nebula along it: between its three samples.
  vec4 nb = s < 0.5 ? mix(drawUser[4], drawUser[5], s * 2.0) : mix(drawUser[5], drawUser[6], s * 2.0 - 1.0);
  float neb = clamp(nb.w, 0.0, 1.0);
  vec3 nebCol = nb.w > 1e-4 ? nb.rgb / nb.w : vec3(0.0);

  // The drive's colours as its gas has them (light/travel_volume.glsl `gasColor`): patches of
  // the palette over the deep blue-violet.
  vec3 own = mix(vec3(0.22, 0.3, 1.0), hue * 0.8, 0.7);
  vec3 col = mix(own, nebCol * 1.5, 0.8 * neb);
  float fade = (1.0 - age) * (1.0 - age);
  // White-hot where it is thickest.
  col = mix(col, vec3(1.1, 1.1, 1.25), 0.2 * core);
  // Looking along it the eye sees through more of its gas, as down a tube: the flat ribbon, seen
  // ever more edge on, glows that much more (up to `ALONG_MAX` times).
  vec3 V = normalize(pos);
  float across2 = 1.0 - pow(dot(V, normalize(vertNormal)), 2.0);
  float through = clamp(inversesqrt(max(across2, 1e-4)), 1.0, ALONG_MAX);
  float a = strength * through * profile * ends * fade * (0.15 + 0.85 * gas + 0.2 * core) * (1.0 + 2.0 * neb);
  outColor = vec4(col * a, 0.0);
}
