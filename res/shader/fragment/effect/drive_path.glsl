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
   in vacuum would: nothing blows it about; it expands outward at a steady
   speed (wider in proportion to its age), and the eddies the ship stirred up
   keep turning, slowing as their gas spreads out (their spin kept as they
   widen), while it erodes into ever sparser wisps and fades out.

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

void main() {
  float s = uv.y * 0.5 + 0.5;
  float age = mix(ageBack, ageOn, s);
  if (age >= 1.0) discard;
  // Expanding at a steady speed: as wide as its age says (uv.x spans the widest).
  float maxAge = max(ageBack, ageOn);
  float width = (1.0 + 2.5 * age) / (1.0 + 2.5 * maxAge);
  float across = uv.x / width;
  float profile = exp(-3.0 * across * across);
  // Its ends: the path's own taper in, or the soft end of the stretch drawn.
  float ends = smoothstep(0.0, taperBack, s) * smoothstep(0.0, taperOn, 1.0 - s);

  // The structure of space: value noise in three scales, the lattice anchored to the world, its
  // domain warped so the gas curls into wisps, each scale giving way to its mean once its cells
  // are smaller than a pixel (no grain far off).
  vec3 q = eyeFrac + pos / cellSize;
  ivec3 base = ivec3(cellBase);
  float px = length(fwidth(q));
  float k1 = 1.0 - smoothstep(0.25, 0.6, px);
  float k2 = 1.0 - smoothstep(0.25, 0.6, px * 3.0);
  float k3 = 1.0 - smoothstep(0.25, 0.6, px * 9.0);
  // The eddies: the warp turns round on itself, each place's wisps circling, never blown away;
  // their spin falls with the square of how far their gas has spread.
  vec3 warp = vec3(valueNoise3(base, q * 0.5, 0x1b2du), valueNoise3(base, q * 0.5 + 31.0, 0x4e6fu),
                   valueNoise3(base, q * 0.5 + 57.0, 0x83a1u)) - 0.5;
  float spin = 0.9 / ((1.0 + 2.5 * age) * (1.0 + 2.5 * age));
  float turn = time * spin * (0.6 + 0.8 * valueNoise3(base, q * 0.25, 0x3f77u));
  float c = cos(turn), sn = sin(turn);
  warp.xy = mat2(c, -sn, sn, c) * warp.xy;
  warp.yz = mat2(c, sn, -sn, c) * warp.yz;
  vec3 w = q + warp * 1.4;
  float n = 0.5 * mix(0.5, valueNoise3(base, w, 0x5a17u), k1)
          + 0.3 * mix(0.5, valueNoise3(base * 3, w * 3.0, 0x2e91u), k2)
          + 0.2 * mix(0.5, valueNoise3(base * 9, w * 9.0, 0x91c3u), k3);
  // Wisps with gaps between them, gathered in clumps of brighter gas.
  // Eroding as it ages: ever fewer, thinner wisps.
  float wisps = smoothstep(0.42 + 0.18 * age, 0.72 + 0.08 * age, n);
  float clumps = smoothstep(0.3, 0.75, valueNoise3(base, q * 0.3, 0x6d19u));
  float gas = wisps * (0.35 + 0.65 * clumps);
  float core = smoothstep(0.72, 0.9, n) * clumps;
  // Its hue drifts slowly along it: broad patches blending into each other.
  float h = clamp(valueNoise3(base, q * 0.2, 0x7c3bu) * 1.3 - 0.15, 0.0, 0.999) * 5.0;
  float hi = floor(h);
  vec3 hue = mix(travelColor((hi + 0.5) / 6.0), travelColor((min(hi + 1.0, 5.0) + 0.5) / 6.0), smoothstep(0.0, 1.0, h - hi));

  // The nebula along it: between its three samples.
  vec4 nb = s < 0.5 ? mix(drawUser[4], drawUser[5], s * 2.0) : mix(drawUser[5], drawUser[6], s * 2.0 - 1.0);
  float neb = clamp(nb.w, 0.0, 1.0);
  vec3 nebCol = nb.w > 1e-4 ? nb.rgb / nb.w : vec3(0.0);

  vec3 own = mix(vec3(0.22, 0.3, 1.0), hue * 0.7, 0.55);
  vec3 col = mix(own, nebCol * 1.5, 0.8 * neb);
  float fade = (1.0 - age) * (1.0 - age);
  // White-hot where it is thickest.
  col = mix(col, vec3(1.1, 1.1, 1.25), 0.45 * core);
  float a = strength * profile * ends * fade * (0.08 + 0.92 * gas + 0.6 * core) * (1.0 + 2.0 * neb);
  outColor = vec4(col * a, 0.0);
}
