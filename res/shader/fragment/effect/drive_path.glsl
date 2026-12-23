#include fragment
#include math
#include lattice_noise
#include travel_palette
#include draw_block

/* -- A drive's path ------------------------------------------------------------------
   The faint gas a ship leaves along the line it flew under its travel drive
   (DriveTraceSystem), drawn additively by TravelSheathSystem on the ribbon of
   vertex/billboard/drive_path.glsl: soft across, drawn out in filaments along
   the way it was laid (lattice noise in the path's own frame, so a place on it
   always shows the same ones), glowing in the drive's colours, brighter and in
   the nebula's colour where it runs through a nebula cloud. It is gas in
   vacuum: nothing holds it, stirs it or winds it up; every part of it flies
   straight out from the path at the speed it was given, so the whole pattern
   grows wider in proportion to its age and keeps its shape, while it thins,
   erodes into ever sparser wisps and fades out.

   drawUser[0]: xy its reach back and on (vertex stage), z its half width,
                w its strength
   drawUser[1]: x its age at its back end, y at its far end (0 fresh .. 1 gone),
                z, w how far in from its back and far ends it tapers (uv.y)
   drawUser[2]: how far along the path its point nearest the eye is, in filaments:
                x whole ones (a multiple of 100), y the rest; z a filament's
                length, w its width
   drawUser[3]: x a whole number of the path's own
   drawUser[4..6]: the nebula at its back end, middle and far end: rgb its
                colour times its density, w its density
----------------------------------------------------------------------------- */

#define strength (drawUser[0].w)
#define ageBack (drawUser[1].x)
#define ageOn (drawUser[1].y)
#define taperBack (drawUser[1].z)
#define taperOn (drawUser[1].w)
#define alongWhole (drawUser[2].x)
#define alongRest (drawUser[2].y)
#define filamentLength (drawUser[2].z)
#define filamentWidth (drawUser[2].w)
#define pathSeed (drawUser[3].x)

// How much wider the ribbon is than the gas's usual width, so its swells stay on it.
const float WIDTH_ROOM = 1.5;

// The widest the gas's outline swells (of its own width), the brightest its colours get, and the light
// too faint to see (under a display's last step in the dark).
const float SWELL_MOST = 1.35;
const float PALETTE_MOST = 1.6;
const float LEAST_LIGHT = 0.0008;

// How much brighter a path is seen straight down its length (the gas looked through).
const float ALONG_MAX = 2.0;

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
  float fade = (1.0 - age) * (1.0 - age);
  float side = clamp(1.0 - uv.x * uv.x, 0.0, 1.0);
  // The nebula along it: between its three samples.
  vec4 nb = s < 0.5 ? mix(drawUser[4], drawUser[5], s * 2.0) : mix(drawUser[5], drawUser[6], s * 2.0 - 1.0);
  float neb = clamp(nb.w, 0.0, 1.0);

  // Its filaments: value noise in the path's frame, long along it. Each scale gives way to its mean
  // once its cells are smaller than a pixel (no grain far off). The gas spreads from the path's axis,
  // so it is sampled that much nearer the axis: its filaments widen as it ages.
  float expand = 1.0 + 2.5 * age;
  vec3 axis = normalize(vertNormal);
  vec3 side1 = normalize(cross(axis, abs(axis.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  vec3 out1 = normalize(normal) * (uv.x * drawUser[0].z / (expand * filamentWidth));
  vec3 q = vec3(alongRest + mix(-drawUser[0].x, drawUser[0].y, s) / filamentLength,
                dot(out1, side1), dot(out1, cross(axis, side1)));
  // Whole cells to every scale the noise is read at (a multiple of 100).
  ivec3 base = ivec3(int(alongWhole), int(pathSeed) * 100, 0);
  float px = length(fwidth(q));
  // The most light the gas could give here (where it swells widest, its densest wisp): too little to
  // see, and none of its structure is worked out.
  float reach = uv.x * WIDTH_ROOM / (width * SWELL_MOST);
  float most = strength * ALONG_MAX * exp(-2.2 * reach * reach) * side * side * ends * fade * 1.2 * (1.0 + 2.0 * neb);
  if (most * PALETTE_MOST < LEAST_LIGHT) discard;
  float k1 = 1.0 - smoothstep(0.25, 0.6, px);
  float k2 = 1.0 - smoothstep(0.25, 0.6, px * 3.0);
  float k3 = 1.0 - smoothstep(0.25, 0.6, px * 9.0);
  float k4 = 1.0 - smoothstep(0.25, 0.6, px * 23.0);
  // Two layers of warp, a broad one and a finer one, so the gas runs in filaments, not blobs.
  vec3 warp = vec3(smoothValueNoise3(base / 2, q * 0.5, 0x1b2du), smoothValueNoise3(base / 2, q * 0.5 + 31.0, 0x4e6fu),
                   smoothValueNoise3(base / 2, q * 0.5 + 57.0, 0x83a1u)) - 0.5;
  vec3 w = q + warp * 0.9;
  if (k2 > 0.0) {
    vec3 fine = vec3(smoothValueNoise3(base * 3, w * 3.0 + 11.0, 0x2f5bu),
                     smoothValueNoise3(base * 3, w * 3.0 + 43.0, 0x61d7u),
                     smoothValueNoise3(base * 3, w * 3.0 + 77.0, 0x9a3fu)) - 0.5;
    w += fine * 0.25 * k2;
  }
  float n = 0.5;
  if (k1 > 0.0) n += 0.5 * k1 * (smoothValueNoise3(base, w, 0x5a17u) - 0.5);
  if (k2 > 0.0) n += 0.27 * k2 * (smoothValueNoise3(base * 3, w * 3.0, 0x2e91u) - 0.5);
  if (k3 > 0.0) n += 0.15 * k3 * (smoothValueNoise3(base * 9, w * 9.0, 0x91c3u) - 0.5);
  if (k4 > 0.0) n += 0.08 * k4 * (smoothValueNoise3(base * 23, w * 23.0, 0x4d27u) - 0.5);
  // Wisps with gaps between them, gathered in clumps of brighter gas.
  // Eroding as it ages: ever fewer, thinner wisps.
  // Its outline is no straight band: it swells and narrows along it (its own noise;
  // the ribbon has room for it, `WIDTH_ROOM`), and toward its edges only its densest wisps are left,
  // so they fray rather than end. Soft across, reaching nothing at the ribbon's sides.
  float swell = 0.65 + 0.7 * smoothValueNoise3(base / 25 * 3, q * 0.12, 0x58e3u);
  float across = uv.x * WIDTH_ROOM / (width * swell);
  float edge = min(across * across, 1.0);
  float profile = exp(-2.2 * across * across) * side * side;
  float wisps = smoothstep(0.35 + 0.18 * age + 0.22 * edge, 0.85 + 0.08 * age + 0.12 * edge, n);
  float clumps = smoothstep(0.3, 0.75, smoothValueNoise3(base / 10 * 3, q * 0.3, 0x6d19u));
  float gas = wisps * (0.35 + 0.65 * clumps);
  float core = smoothstep(0.72, 0.9, n) * clumps;
  // Its hue drifts slowly along it, the same for all the paths of ships that fly together.
  ivec3 stretch = ivec3(int(alongWhole) / 20 * 3, 0, 0);
  vec3 own = travelGasColor(smoothValueNoise3(stretch, vec3(q.x * 0.15, 0.0, 0.0), 0x7c3bu));

  vec3 nebCol = nb.w > 1e-4 ? nb.rgb / nb.w : vec3(0.0);

  vec3 col = mix(own, nebCol * 1.5, 0.8 * neb);
  // White-hot where it is thickest.
  col = mix(col, vec3(1.1, 1.1, 1.25), 0.2 * core);
  // Looking along it the eye sees through more of its gas, as down a tube: the flat ribbon, seen
  // ever more edge on, glows that much more (up to `ALONG_MAX` times).
  vec3 V = normalize(pos);
  float across2 = 1.0 - pow2(dot(V, normalize(vertNormal)));
  float through = clamp(inversesqrt(max(across2, 1e-4)), 1.0, ALONG_MAX);
  float a = strength * through * profile * ends * fade * (0.15 + 0.85 * gas + 0.2 * core) * (1.0 + 2.0 * neb);
  outColor = vec4(col * a, 0.0);
}
