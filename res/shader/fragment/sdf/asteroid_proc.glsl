#include fragment
#include math
#include noise

/* -- Procedural asteroid density -----------------------------------------------
   Signed distance (negative inside) of one procedural asteroid over [-1,1]^3,
   one z-slice per pass (`TexGen.Volume`). The body is built from features the
   generator (AsteroidProcMesh.lua) rolls from the asteroid's seed in Lua and
   passes as arrays, so a seed gives the same rock on any GPU; only the fine
   noise is evaluated here.

   Order: domain warp -> base (turned ellipsoid lobes with broken faces, fused
   together, angular rubble) -> large-scale deformation -> facet planes cut it ->
   craters (bowl, raised rim, ejecta) -> boulders -> broken blocks and the
   fractures between them (voronoi cells), ridges -> fine bumps -> a carved cave.
   What only roughens the surface is left out of texels far from it. The features
   are rolled in the rock's own units and `frame.x` scales the whole rock into
   the volume.

   `AsteroidSurface.lua` says the same body in Lua, down to the craters: a change
   to it here is made there too.
----------------------------------------------------------------------------- */

#define MAX_LOBES    12
#define MAX_PLANES   16
#define MAX_RUBBLE   32
#define MAX_CRATERS  48
#define MAX_BOULDERS 32
#define MAX_CHIPS    48
#define MAX_HOLES    12
#define MAX_CARVE    8

// `TexGen.Volume` writes the slice's origin, du and dv into the first three members.
#group 2
layout(std140) uniform Params {
    vec4 genOrigin;
    vec4 genDu;
    vec4 genDv;
    vec4 frame;       // x scale into the volume, y lobes, z lobe smoothing, w large deformation
    vec4 counts;      // x planes, y rubble spheres, z craters, w boulders
    vec4 blend;       // x facet bevel, y rubble smoothing, z boulder smoothing, w warp
    vec4 noiseA;      // x noise seed, y bump amplitude, z bump frequency, w bump octaves
    vec4 noiseB;      // x fracture depth, y fracture frequency, z fracture width, w ridge height
    vec4 ridgeA;      // x ridge frequency, y crater ejecta rays, z large deformation frequency, w holes
    vec4 strata;      // xyz bedding direction, w ledge height (0: none)
    vec4 strataB;     // x layers per unit, y wobble, z chip smoothing, w chips
    vec4 lobes[MAX_LOBES * 3];       // per lobe: xyz centre; xyz semi-axes; rotation quaternion
    vec4 chips[MAX_CHIPS * 2];       // per chip: xyz centre, w reach; xyz scar normal, w depth
    vec4 broken;      // x how deep the lobes' broken faces cut (a share of them), y how far blocks of the
                      // surface step in and out, z blocks per unit
    vec4 crag;        // x crest height, y frequency, z octaves, w sharpness
    vec4 holes[MAX_HOLES * 2];       // per cave: xyz one end, w radius (half its width, about); xyz the other end
    vec4 planes[MAX_PLANES];         // xyz normal, w distance from the centre
    vec4 rubble[MAX_RUBBLE];         // xyz centre, w radius (of the ball round it)
    vec4 craters[MAX_CRATERS];       // xyz centre (on the surface), w radius
    vec4 craterShape[MAX_CRATERS];   // x depth, y rim height, z rim width, w floor (0..1)
    vec4 boulders[MAX_BOULDERS];     // xyz centre, w radius (of the ball round it)
    vec4 carve;       // x cave capsules, y chamber (0: none), z wall noise (a share of the radius), w its frequency
    vec4 carveCaps[MAX_CARVE * 2];   // per capsule: xyz one end, w radius; xyz the other end
    vec4 carveRoom[3];               // the chamber: xyz centre; xyz semi-axes; rotation quaternion
    vec4 carveMouth[3];  // the mouth's funnel: xyz mouth, w rim radius; xyz outward axis, w its depth;
                         // x outline wander, y rim blocks, z cap above the mouth, w radius at its foot
    vec4 carveCut[4];    // the cut a base stands in: xyz its floor's middle, w half its length (0: none); xyz outward
                         // axis, w half its width; xyz along it, w its corners' radius; x benches, y how high and
                         // z how wide each is, w how far its broken walls step back
};
#define origin genOrigin.xyz
#define du genDu.xyz
#define dv genDv.xyz

float smin(float a, float b, float k) {
  if (k <= 0.0) return min(a, b);
  float h = saturate(0.5 + 0.5 * (b - a) / k);
  return mix(b, a, h) - k * h * (1.0 - h);
}

float smax(float a, float b, float k) {
  return -smin(-a, -b, k);
}

// Ellipsoid distance bound (iq)
float sdEllipsoid(vec3 p, vec3 r) {
  float k0 = length(p / r);
  float k1 = length(p / (r * r));
  return k0 * (k0 - 1.0) / max(k1, 1e-6);
}

// Hash without sine (Hoskins): stable for the large lattice coordinates fine noise reaches
vec3 hash33(vec3 p3) {
  p3 = fract(p3 * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yxz + 33.33);
  return fract((p3.xxy + p3.yxx) * p3.zyx);
}

float vnoise(vec3 p) {
  vec3 i = floor(p);
  vec3 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  float a = hash33(i + vec3(0, 0, 0)).x, b = hash33(i + vec3(1, 0, 0)).x;
  float c = hash33(i + vec3(0, 1, 0)).x, d = hash33(i + vec3(1, 1, 0)).x;
  float e = hash33(i + vec3(0, 0, 1)).x, g = hash33(i + vec3(1, 0, 1)).x;
  float h = hash33(i + vec3(0, 1, 1)).x, k = hash33(i + vec3(1, 1, 1)).x;
  return mix(mix(mix(a, b, f.x), mix(c, d, f.x), f.y),
             mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

// fBm in [-0.5, 0.5]
float fbm(vec3 p, int octaves) {
  float a = 0.0, w = 0.5, tw = 0.0;
  for (int i = 0; i < 8; i++) {
    if (i >= octaves) break;
    a += w * (vnoise(p) - 0.5);
    tw += w;
    w *= 0.5;
    p = p * 2.03 + vec3(17.1, 3.7, 9.2);
  }
  return a / max(tw, 1e-6);
}

// Ridged fBm in [0, 1]: sharp crests where the noise crosses its middle
float ridged(vec3 p, int octaves) {
  float a = 0.0, w = 0.5, tw = 0.0;
  for (int i = 0; i < 6; i++) {
    if (i >= octaves) break;
    float n = 1.0 - abs(2.0 * vnoise(p) - 1.0);
    a += w * n * n;
    tw += w;
    w *= 0.5;
    p = p * 2.1 + vec3(5.3, 11.9, 2.1);
  }
  return a / max(tw, 1e-6);
}

// Ridged multifractal in [0, 1]: each octave weighted by the crest below it, so
// crests grow sharp spurs and the gullies between them stay smooth
float ridgedMulti(vec3 p, int octaves, float sharp) {
  float a = 0.0, w = 1.0, tw = 0.0, prev = 1.0;
  for (int i = 0; i < 6; i++) {
    if (i >= octaves) break;
    float n = pow(1.0 - abs(2.0 * vnoise(p) - 1.0), sharp);
    a += w * n * prev;
    tw += w;
    prev = n;
    w *= 0.5;
    p = p * 2.07 + vec3(3.1, 7.7, 1.9);
  }
  return a / max(tw, 1e-6);
}

// The rock's blocks, as voronoi cells: x how far p is from the wall between its cell and the next
// (F2 - F1, ~0 on it), y how far the cell stands out (-1..1), its top a little tilted
vec2 voronoiBlock(vec3 p, float s) {
  vec3 f = floor(p);
  float d1 = 1e9, d2 = 1e9;
  vec3 cell = f, at = p;
  for (int x = -1; x <= 1; x++)
  for (int y = -1; y <= 1; y++)
  for (int z = -1; z <= 1; z++) {
    vec3 c = f + vec3(float(x), float(y), float(z));
    vec3 q = c + hash33(c + s);
    float d = dot(p - q, p - q);
    if (d < d1) { d2 = d1; d1 = d; cell = c; at = q; }
    else if (d < d2) { d2 = d; }
  }
  vec3 h = hash33(cell + s + 11.3) * 2.0 - 1.0;
  return vec2(sqrt(d2) - sqrt(d1), 0.6 * h.x + 0.9 * dot(p - at, h.yzx));
}

// Seven directions spread over the half sphere: the faces of a broken block, with their opposites
const vec3 FACES[7] = vec3[7](
  vec3(0.98, 0.17, 0.10), vec3(-0.21, 0.96, 0.19), vec3(0.09, -0.24, 0.97), vec3(0.62, 0.60, 0.51),
  vec3(-0.66, 0.49, 0.57), vec3(0.55, -0.68, 0.49), vec3(-0.50, -0.57, 0.65));

// How far u lies outside a block whose faces are 1 off its middle, about (each face at its own distance,
// no two opposite ones alike), `cut` (0..1) how much nearer the nearest are.
float blockLevel(vec3 u, float cut, float id) {
  u += 0.12 * vec3(0.6, -0.8, 0.5);
  float m = 0.0;
  for (int i = 0; i < 7; i++) {
    float off = 1.0 - cut * fract(0.37 + 0.618 * float(i) + 0.271 * id);
    m = max(m, abs(dot(u, FACES[i])) / off);
  }
  return m - 1.0;
}

// An angular boulder in the ball of radius r round the origin, turned and proportioned by `id`.
float sdBoulder(vec3 p, float r, float id) {
  float ball = length(p) - r;
  if (ball > 0.6 * r) return ball + 0.12 * r;   // far off, the ball does
  vec3 h = hash33(vec3(id * 3.1 + 7.7, id * 1.7 + 2.3, id + 5.9));
  vec3 a = normalize(h * 2.0 - 1.0 + vec3(1e-3));
  vec3 b = normalize(cross(a, vec3(h.z - 0.5, h.x - 0.5, 0.61)));
  vec3 u = vec3(dot(p, a), dot(p, b), dot(p, cross(a, b))) / (r * vec3(1.0, mix(0.7, 0.95, h.y), mix(0.55, 0.85, h.z)));
  return max(blockLevel(u, 0.35, id) * 0.6 * r, ball);
}

// The height (in crater radii) a crater adds at normalized distance t from its
// centre: a bowl with a flattened floor, a raised rim, and ejecta falling off outside.
float craterProfile(float t, vec4 s, float rays) {
  float depth = s.x, rimH = s.y, rimW = s.z, floorF = s.w;
  float cavity = (t * t - 1.0) * depth;
  float floorH = -depth * (1.0 - 0.6 * floorF);
  cavity = smax(cavity, floorH, 0.15 * depth);
  float rimX = min(t - 1.0 - rimW, 0.0);
  float rim = rimH * rimX * rimX / max(rimW * rimW, 1e-4);
  float h = smin(cavity, rim, 0.2 * rimW + 0.02);
  // Ejecta blanket: a thin raised apron with rays, fading by ~2.5 radii
  float ej = t > 1.0 ? rimH * 0.35 * exp(-3.0 * (t - 1.0)) * (0.6 + 0.4 * rays) : 0.0;
  return h + ej;
}

// v turned by the inverse of the unit quaternion r
vec3 unrotate(vec3 v, vec4 r) {
  vec3 u = -r.xyz;
  vec3 t = 2.0 * cross(u, v);
  return v + r.w * t + cross(u, t);
}

// A value per voronoi cell (0..1): it steps where cells meet, so an edge offset by it breaks into blocks
float cellValue(vec3 p) {
  vec3 f = floor(p);
  float best = 1e9, v = 0.0;
  for (int x = -1; x <= 1; x++)
  for (int y = -1; y <= 1; y++)
  for (int z = -1; z <= 1; z++) {
    vec3 c = f + vec3(float(x), float(y), float(z));
    vec3 e = p - c - hash33(c);
    float dd = dot(e, e);
    if (dd < best) { best = dd; v = hash33(c + 19.7).y; }
  }
  return v;
}

// The cave's mouth (> 0 inside): a funnel round the mouth's axis, widening from its foot radius at
// `depth` under the rock's surface (`below`: how far p lies inside the rock before the cave, so the
// funnel follows the surface it meets) to the rim radius at it; along the axis it narrows again
// below the mouth, so a curved surface gets a hollow, not a slice off its top. It is a cleft the rock broke open
// along: longer one way than the other, its outline of flat faces that meet at corners, stepped by voronoi
// blocks and lumps (broken rim blocks, ledges, small overhangs); the throat under it is longer that way too,
// and the blocks and lumps roughen the floor. Every term only widens it.
float mouthCut(vec3 p, float below, float seed) {
  vec4 a = carveMouth[0];
  vec4 b = carveMouth[1];
  vec4 k = carveMouth[2];
  vec3 rel = p - a.xyz;
  float s = dot(rel, b.xyz);              // > 0 out along the axis
  if (s < -3.0 * b.w || s > k.z) return -1e9;
  vec3 radial = rel - b.xyz * s;
  float rd = length(radial);
  float grow = a.w - k.w;
  if (rd > 2.5 * k.w + grow * (1.9 + k.x + k.y + 0.25) + 0.02) return -1e9;
  vec3 dir = radial / max(rd, 1e-6);
  float t = min(1.0 - smoothstep(0.0, b.w, below), smoothstep(-2.0 * b.w, b.w, s));  // 1 at the rim, 0 at the foot
  float fade = 1.0 - smoothstep(b.w, 2.0 * b.w, below);  // the throat's wander, gone deeper in
  vec3 across = normalize(cross(b.xyz, abs(b.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  vec3 lay = hash33(vec3(seed + 3.3, seed * 1.7 + 8.1, 5.9));
  float turn = atan(dot(dir, cross(b.xyz, across)), dot(dir, across));
  float cleft = 0.5 + 0.5 * cos(2.0 * (turn - 3.14159 * lay.x));
  cleft *= cleft * mix(0.45, 1.0, lay.y);
  float face = 1.6;    // how far out the nearest of five flats lies this way (0.7..1.6)
  for (int i = 0; i < 5; i++) {
    vec3 h = hash33(vec3(float(i) * 7.3 + seed, 2.7, lay.z * 40.0));
    float c = cos(turn - 1.25664 * (float(i) + 0.7 * h.x));
    if (c > 0.3) face = min(face, mix(0.7, 1.05, h.y) / c);
  }
  float outline = 0.85 * (face - 0.7) / 0.9 + 0.15 * vnoise(dir * 4.3 + seed * 0.53);
  float throat = 0.7 * vnoise(dir * 2.3 + seed * 0.71) + 0.3 * vnoise(p * carve.w * 2.0 + seed);
  float blocks = cellValue(p * carve.w * 2.5 + seed);
  float lumps = vnoise(p * carve.w * 1.5 + seed + 23.1);
  float r = k.w * (1.0 + fade * (0.5 * throat + 0.9 * cleft))
          + grow * (t * ((1.0 - k.x) + 2.0 * k.x * outline + 0.9 * cleft)
                    + (0.25 * fade + 0.75 * t) * (k.y * blocks + 0.25 * lumps));
  return min(r - rd, k.z - s);
}

// How far p lies inside the cut (> 0): a level floor under steep walls that step back in benches, their faces broken
// along the blocks the rock was blasted out in. The noise only widens it.
float cutPit(vec3 p, float seed) {
  vec3 rel = p - carveCut[0].xyz;
  vec3 axis = carveCut[1].xyz;
  vec3 along = carveCut[2].xyz;
  float z = dot(rel, axis);
  float rc = carveCut[2].w;
  vec2 q = abs(vec2(dot(rel, along), dot(rel, cross(axis, along)))) - vec2(carveCut[0].w, carveCut[1].w) + rc;
  float side = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - rc;
  vec4 b = carveCut[3];
  if (z < -0.05 || side > b.x * b.z + b.w + 0.3 * max(z, 0.0) + 0.05) return -max(-z, side);
  side -= b.w * (0.55 * cellValue(p * 9.0 + seed) + 0.45 * vnoise(p * 14.0 + seed + 5.7));
  side -= 0.12 * max(z, 0.0);  // the faces lean back
  float inside = min(-side, z);
  for (int i = 1; i < 6; i++) {
    if (float(i) > b.x) break;
    float k = float(i);
    float ledge = b.y * (k + 0.25 * (vnoise(p * 5.0 + seed + k * 7.3) - 0.5));
    inside = max(inside, min(b.z * k - side, z - ledge));
  }
  return inside;
}

float density(vec3 p) {
  float seed = noiseA.x;

  // Domain warp: bends the lobes and plane cuts into a lumpier body
  vec3 w = vec3(vnoise(p * 1.7 + seed), vnoise(p * 1.7 + seed + 31.7), vnoise(p * 1.7 + seed + 67.3)) - 0.5;
  vec3 q = p + blend.w * w;

  // Base: turned ellipsoid lobes fused together
  float d = 1e9;
  int nLobes = int(frame.y);
  for (int i = 0; i < MAX_LOBES; i++) {
    if (i >= nLobes) break;
    vec3 lp = unrotate(q - lobes[i * 3].xyz, lobes[i * 3 + 2]);
    vec3 la = lobes[i * 3 + 1].xyz;
    float e = sdEllipsoid(lp, la);
    // Broken faces: each lobe keeps inside its ellipsoid, cut by flats all round
    if (broken.x > 0.0) {
      e = smax(e, blockLevel(lp / la, broken.x, float(i) + seed) * min(la.x, min(la.y, la.z)), 0.02);
    }
    d = smin(d, e, frame.z);
  }

  // Large-scale deformation: swells and hollows a good part of the radius deep
  if (frame.w > 0.0) {
    d -= frame.w * 2.0 * fbm(q * ridgeA.z + seed * 0.37, 3);
  }

  // Crags: ridged crests and gullies across the whole body
  if (crag.x > 0.0) {
    d -= crag.x * (ridgedMulti(q * crag.y + seed * 0.71, int(crag.z), crag.w) - 0.35);
  }

  // Caves and arches: hollows carved into (and through) the rock
  int nHoles = int(ridgeA.w);
  for (int i = 0; i < MAX_HOLES; i++) {
    if (i >= nHoles) break;
    // A cleft between two points, longer along one crack than across it, its walls the flat faces rock
    // breaks along, wandering a little
    vec4 a = holes[i * 2];
    vec3 ab = holes[i * 2 + 1].xyz - a.xyz;
    float t = clamp(dot(q - a.xyz, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);
    float wob = 0.5 * (vnoise(q * 5.0 + float(i) * 4.3) - 0.5) + 0.3 * (vnoise(q * 13.0 + float(i) * 1.7) - 0.5);
    float r = a.w * (0.85 + 0.55 * sin(t * PI) + wob);
    vec3 h = hash33(vec3(float(i) * 3.7 + 1.9, float(i) + 6.1, fract(seed * 0.137) * 9.0 + 2.3));
    vec3 along = normalize(ab + vec3(1e-4));
    vec3 u = normalize(cross(along, h * 2.0 - 1.0 + vec3(1e-3)));
    vec3 o = q - a.xyz - ab * t;
    vec3 k = vec3(dot(o, u) / 1.35, dot(o, cross(along, u)) / mix(0.5, 0.75, h.x), dot(o, along)) / r;
    d = smax(d, -0.55 * r * blockLevel(k, 0.4, h.y * 9.0), 0.012);
  }

  // Rubble: broken lumps stuck together into the body
  int nRubble = int(counts.y);
  for (int i = 0; i < MAX_RUBBLE; i++) {
    if (i >= nRubble) break;
    vec4 r = rubble[i];
    d = smin(d, sdBoulder(q - r.xyz, r.w, float(i) + 40.0), blend.y);
  }

  // Facets: planes slicing the body (shards and broken fragments)
  int nPlanes = int(counts.x);
  for (int i = 0; i < MAX_PLANES; i++) {
    if (i >= nPlanes) break;
    vec4 pl = planes[i];
    // Slightly wavy planes, so faces read as fractured rock, not machined
    float wav = 0.015 * (vnoise(q * 6.0 + float(i) * 7.1 + seed) - 0.5);
    d = smax(d, dot(q, pl.xyz) - pl.w + wav, blend.x);
  }

  // Chips: flat scars where a piece broke off near one point (the plane cuts
  // only inside the chip's reach), at every size: stepped faces, notched edges
  int nChips = int(strataB.w);
  for (int i = 0; i < MAX_CHIPS; i++) {
    if (i >= nChips) break;
    vec4 a = chips[i * 2];
    vec4 b = chips[i * 2 + 1];
    vec3 rel = q - a.xyz;
    float above = dot(rel, b.xyz) + b.w;   // > 0 above the scar's plane
    // > 0 within its reach, whose walls are flat faces too: a deep scar is an angular notch, no round hole
    float inside = a.w - length(rel);
    if (inside > -0.5 * a.w) {
      float id = float(i) + fract(seed * 0.137) * 9.0;
      vec3 h = hash33(vec3(id * 1.9 + 4.1, id + 3.3, id * 0.7 + 8.9));
      vec3 u = normalize(cross(b.xyz, h * 2.0 - 1.0 + vec3(1e-3)));
      vec3 k = vec3(dot(rel, u) / 1.45, dot(rel, cross(b.xyz, u)) / mix(0.8, 1.15, h.x), dot(rel, b.xyz)) / a.w;
      inside = -0.6 * a.w * blockLevel(k, 0.35, id);
    }
    d = smax(d, min(above, inside), strataB.z);
  }

  // Strata: ledges along the bedding direction, the layers wobbling a little
  if (strata.w > 0.0) {
    float x = dot(q, strata.xyz) * strataB.x + strataB.y * (vnoise(q * 2.3 + seed) - 0.5) * 2.0
            + 0.6 * (vnoise(q * 5.1 + seed * 1.3) - 0.5);
    float f = fract(x);
    // A sawtooth with a short riser: flat treads, sharp steps
    d += strata.w * (smoothstep(0.0, 0.12, f) - f);
  }

  // Craters
  int nCraters = int(counts.z);
  float h = 0.0;
  for (int i = 0; i < MAX_CRATERS; i++) {
    if (i >= nCraters) break;
    vec4 c = craters[i];
    float t = length(p - c.xyz) / c.w;
    if (t < 3.5) {
      vec3 dir = normalize(p - c.xyz + 1e-5);
      // An irregular outline: the rim wanders in and out around the crater
      t *= 1.0 + 0.22 * (vnoise(dir * 3.0 + float(i) * 5.7 + seed) - 0.5);
      float rays = ridgeA.y > 0.0 ? vnoise(dir * 9.0 + float(i) * 3.3) : 0.5;
      vec4 cs = craterShape[i];
      cs.y *= 0.6 + 0.8 * vnoise(dir * 4.0 + float(i) * 2.9); // a broken, uneven rim
      h += craterProfile(t, cs, rays) * c.w;
    }
  }
  d -= h;

  // Boulders sitting on the surface
  int nBoulders = int(counts.w);
  for (int i = 0; i < MAX_BOULDERS; i++) {
    if (i >= nBoulders) break;
    vec4 b = boulders[i];
    d = smin(d, sdBoulder(p - b.xyz, b.w, float(i)), blend.z);
  }

  // The relief that only roughens the surface, near it
  if (abs(d) < 0.3) {
    // Blocks: the surface steps in and out where it broke along its joints, and fractures run between them
    if (broken.y > 0.0) {
      vec2 k = voronoiBlock(q * broken.z, seed + 3.0);
      d -= broken.y * k.y * smoothstep(0.0, 0.12, k.x);
    }
    if (noiseB.x > 0.0) {
      vec2 k = voronoiBlock(q * noiseB.y, seed);
      d += noiseB.x * (1.0 - smoothstep(0.0, noiseB.z, k.x));
    }

    // Ridges: sharp crests (scarps, layered rock)
    if (noiseB.w > 0.0) {
      d -= noiseB.w * (ridged(q * ridgeA.x + seed, 4) - 0.5);
    }

    // Fine bumps
    d -= noiseA.y * fbm(q * noiseA.z + seed, int(noiseA.w));
  }

  // Carved cave: a tunnel of capsules from a flared mouth to a chamber, and thin shafts. Last and in
  // unwarped coordinates, so nothing after it refills it and its core lies where it was rolled;
  // the wall noise only widens it.
  if (carve.x > 0.0 || carve.y > 0.0) {
    float cut = -1e9;  // > 0 inside the cave
    int nCaps = int(carve.x);
    for (int i = 0; i < MAX_CARVE; i++) {
      if (i >= nCaps) break;
      vec4 a = carveCaps[i * 2];
      vec3 ab = carveCaps[i * 2 + 1].xyz - a.xyz;
      float t = clamp(dot(p - a.xyz, ab) / max(dot(ab, ab), 1e-9), 0.0, 1.0);
      float r = a.w * (1.0 + carve.z * vnoise(p * carve.w + float(i) * 5.3 + seed));
      cut = max(cut, r - length(p - a.xyz - ab * t));
    }
    if (carve.y > 0.0) {
      vec3 ra = carveRoom[1].xyz;
      vec3 lp = unrotate(p - carveRoom[0].xyz, carveRoom[2]);
      float widen = carve.z * min(ra.x, min(ra.y, ra.z)) * vnoise(p * carve.w * 0.5 + seed + 41.9);
      cut = max(cut, widen - sdEllipsoid(lp, ra));
    }
    if (carveMouth[0].w > 0.0) cut = max(cut, mouthCut(p, max(-d, 0.0), seed));
    if (carveCut[0].w > 0.0) cut = max(cut, cutPit(p, seed));
    d = smax(d, cut, 0.02);
  }
  return d;
}

void main() {
  vec3 p = origin + du * uv.x + dv * uv.y;
  outColor.x = density(p / frame.x) * frame.x;
}
