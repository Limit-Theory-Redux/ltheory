#ifndef include_ground_marks
#define include_ground_marks

/* -- What marks the ground of each kind of world ---------------------------------------
   Over what the ground is made of (include/planet_ground): the marks its wind, water, frost, heat and impacts leave,
   at their real sizes, each where its own cause is (`GroundSite`), so worlds differ by what happens on them and not
   by a list of types.
   - Loose sand: wind ripples, a hand apart, and larger ones: megaripples of coarse grain on patches of it; in thin
     air a second kind everywhere, 1 to 5 m apart (Lapotre et al. 2016).
   - Steep rock: its beds, hard ones standing out over soft ones.
   - Dry plains: a pavement of pebbles (65 to 95% cover: Wood et al. 2005).
   - Dried lakes: salt's polygons, 1 to 2 m across, their edges raised (Lasser et al. 2023), and cracked mud, 10 cm.
   - Ground frozen for good (below -4 C): polygons some 12 m across, troughs over their wedges of ice.
   - Airless ground: craters down to a step's width, each doubling of size about as much of the ground: 3% (the counts
     at Apollo 15, 0.0084 r^-2 a square metre, make it 3.7%, other maria's 1.1 to 6.5: Minton et al. 2019).
   - Young lava: its crust's cooling cracks, metres apart, ropes where it wrinkled as it flowed, clinker on steeper
     ground.
   - Bare ice under wind: blue ice scoured clean of snow, darker (0.56 to snow's 0.8), rippled.
   Fragment stage; needs planet_ground with `PLANET_GROUND_VOLUME`, and `uniform sampler3D groundCells`
   (gen/ground_cells) in the including shader's group 3.
---------------------------------------------------------------------------------- */

#include planet_ground

struct GroundSite {
  float sand;     // the share of it under loose sand
  vec3 wind;      // its wind's way (unit, along the ground)
  float thin;     // how thin its air is: 0 an Earth's, 1 a Mars's
  float stones;   // the share of its plain ground pebbles pave
  float beds;     // how far its rock shows its beds
  float altM;     // how high it stands (metres)
  vec3 rise;      // its slope: rise over run, up it
  float salt;     // the share of it under a dried lake's salt, and cracked mud
  float mud;
  float frost;    // how far frost has parted it into polygons
  float impacts;  // how cratered it is
  float crust;    // how much of it is a lava flow's crust
  float ice;      // how much of it is ice under wind
};

const float kCellVolumeCells = 8.0;   // lattice cells a side (the volume repeats)
const float kCellVolumeTexels = 8.0;  // texels a cell

// The cell `metres` across that `p` lies in, seen at the footprint `foot` (radians), its lattice moved by `stray`
// (cells, small): x the distance to its border, yzw the place from its centre (cells). `own` three values of its own:
// the cells' outlines repeat with the volume, these do not.
vec4 groundCell(PlanetPoint p, float metres, float radiusM, float foot, vec3 stray, uint salt, out vec3 own) {
  float freq = radiusM / metres;
  vec3 cell, place;
  groundLattice(p, freq, cell, place);
  vec3 q = mod(cell, kCellVolumeCells) + place + stray;
  float lod = log2(max(kCellVolumeTexels * foot * freq, 1.0));
  vec4 c = textureLod(groundCells, q / kCellVolumeCells, lod);
  own = cellHash(mod(cell + floor(place + stray - c.yzw), kGroundPeriod), salt);
  return c;
}

// The same cell's place alone, read from the one texel there: exact up to the cell's border, where a blend of texels of
// two cells would be no place at all. For cells well over a pixel wide.
vec3 groundCellPlace(PlanetPoint p, float metres, float radiusM, vec3 stray, uint salt, out vec3 own) {
  vec3 cell, place;
  groundLattice(p, radiusM / metres, cell, place);
  vec3 q = mod(cell, kCellVolumeCells) + place + stray;
  vec3 texel = (floor(q * kCellVolumeTexels) + 0.5) / kCellVolumeTexels;
  vec3 c = textureLod(groundCells, texel / kCellVolumeCells, 0.0).yzw + q - texel;
  own = cellHash(mod(cell + floor(place + stray - c), kGroundPeriod), salt);
  return c;
}

// The share of a pixel `foot` across that a seam `wide` either side of a border takes, `d` from it (one unit).
float groundSeam(float d, float wide, float foot) {
  return saturate((wide - d) / max(foot, 1e-5) + 0.5) * min(1.0, 2.0 * wide / max(foot, 1e-5));
}

// How ripples lie: each cell of a lattice, `waves` of them wide, has a train of its own, turned by up to `turn`
// (radians). Where trains cancel out the crests die away, the sooner the larger `rise`: 0 keeps all as high.
struct RippleTrains {
  float waves, turn, rise;
};

// A decimetre's: long even crests that fork, end and close on each other every few ripples.
const RippleTrains kFineRipples = RippleTrains(6.0, 0.25, 0.035);
// The wide ones of thin air and coarse grain: short winding crests, high in the middle and low at their ends.
const RippleTrains kWideRipples = RippleTrains(1.6, 0.35, 0.4);

// Ripples `metres` apart on ground whose up is `n`, their crests across `way` (unit, along the ground), seen at the
// footprint `foot` (radians): x their height (about -1..1), y its slope along `way` (a radian of their phase), 0 where
// a pixel hides them. Their spacing differs a little from train to train, and over some ten of them they wander.
vec2 groundRipples(PlanetPoint p, vec3 n, float metres, float radiusM, float foot, vec3 way, uint salt,
                   RippleTrains trains) {
  const float kSpread = 0.2;  // the most a train's spacing is off the mean
  float freq = radiusM / metres;
  float fade = detailFade(foot, 1.3 * freq);
  if (fade <= 0.0) return vec2(0.0);
  vec3 cell, place;
  groundLattice(p, freq / trains.waves, cell, place);
  float wander = freq / 11.0;
  place += 0.8 / trains.waves * groundNoise(p, 11.0 * metres, radiusM, foot, salt + 500u).yzw / wander;
  vec3 across = cross(n, way);
  vec3 corner = floor(place - 0.5);
  vec2 sum = vec2(0.0);
  for (int k = 0; k < 8; ++k) {
    vec3 o = corner + vec3(float(k & 1), float((k >> 1) & 1), float(k >> 2));
    vec3 own = cellHash(mod(cell + o, kGroundPeriod), salt);
    vec3 v = place - o - 0.35 - 0.3 * own;
    float w = max(1.0 - dot(v, v) / 0.72, 0.0);
    float along = dot(v, way) + trains.turn * (2.0 * own.y - 1.0) * dot(v, across);
    float phase = along * (1.0 + kSpread * (2.0 * own.z - 1.0)) * 6.2831853 * trains.waves;
    sum += w * w * vec2(cos(phase), sin(phase));
  }
  sum *= (1.0 + 0.3 * trains.rise) / (length(sum) + trains.rise);
  // Gentle up the wind and steep down it.
  float c = sum.x, s = sum.y;
  return fade * vec2(c + 0.5 * s * c, -s + 0.5 * (c * c - s * s));
}

// Craters `metres` apart at most, seen at the footprint `foot` (radians), one a lattice cell: x their height, in
// metres, yzw its slope over the unit sphere (per radian). Most are old, soft and shallow.
vec4 groundCrater(PlanetPoint p, float metres, float radiusM, float foot, float share, uint salt) {
  float freq = radiusM / metres;
  float fade = detailFade(foot, 4.0 * freq);
  if (fade <= 0.0) return vec4(0.0);
  vec3 cell, place;
  groundLattice(p, freq, cell, place);
  vec3 r = cellHash(cell, salt), age = cellHash(cell, salt + 1u);
  if (age.x > share) return vec4(0.0);
  float radius = 0.13 + 0.14 * r.x;
  vec3 v = place - (0.45 + 0.1 * r);
  float dist = length(v), d = dist / radius;
  if (d > 1.65) return vec4(0.0);
  float fresh = age.y * age.y * age.y;
  float deep = mix(0.05, 0.2, fresh) * 2.0 * radius;
  float edge = 1.0 - smoothstep(1.2, 1.65, d);
  float hump = exp(-pow2((d - 1.0) * mix(2.6, 4.5, fresh)));
  float inside = saturate(1.0 - d * d);
  float height = edge * 0.25 * hump - inside * inside * 0.5 - inside * 0.5;
  float slope = d < 1.0 ? 2.0 * d * inside + d : 0.0;
  slope += -0.5 * edge * hump * pow2(mix(2.6, 4.5, fresh)) * (d - 1.0);
  return fade * deep * vec4(height * metres, slope / radius * v / max(dist, 1e-6) * radiusM);
}

// Marks the ground `g`, at `p` (direction `n`), whose plane rises `steep` over its run, seen at the footprint `foot`
// (radians) on a world `radiusM` metres in radius. `high` its soil's colour, `peak` its rock's.
void markGround(inout PlanetGround g, GroundSite at, PlanetPoint p, vec3 n, float steep, float foot, float radiusM,
                vec3 high, vec3 peak, float seed) {
  uint salt = uint(seed * 65535.0) + 1400u;
  float footM = foot * radiusM;
  float level = 1.0 - smoothstep(0.1, 0.35, steep);
  float bare = saturate(g.layers.soil);
  vec3 slope = vec3(0.0);

  // Rock's beds: each as hard as it is, the hard ones paler and standing out, a shadow line under each.
  if (at.beds > 0.0 && g.layers.rock > 0.0) {
    float z = at.altM + 2.5 * g.broad.x + 0.8 * g.broad.y;
    float along = footM * steep / sqrt(1.0 + steep * steep);  // a pixel's height on the wall
    float tone = 0.0, ledge = 0.0;
    float thick = 7.0;
    for (int i = 0; i < 3; ++i) {
      float seen = 1.0 - smoothstep(0.25, 0.8, along / thick);
      if (seen <= 0.0) break;
      float y = z / thick, bed = floor(y), f = y - bed;
      vec3 own = cellHash(vec3(mod(bed, 65536.0), 3.0, float(i)), salt), next = cellHash(
          vec3(mod(bed + 1.0, 65536.0), 3.0, float(i)), salt);
      float soft = max(along / thick, 0.06);
      float top = 0.55 + 0.4 * own.y;  // where in its share of the height the bed ends
      float over = saturate((f - top) / soft + 0.5);
      tone += seen * (mix(own.x, next.x, over) - 0.5) * (i == 0 ? 0.55 : 0.4);
      // The wall leans back over a bed's top and stands out over a soft one's.
      float edge = max(1.0 - abs(f - top) / (2.0 * soft), 0.0);
      ledge += seen * edge * (own.x - next.x) * 0.9;
      tone -= seen * 0.35 * edge * max(next.x - own.x, 0.0);
      thick *= 0.27;
    }
    float share = at.beds * g.layers.rock;
    g.albedo *= 1.0 + share * tone;
    slope += share * ledge * at.rise / max(steep, 0.05);
  }

  // Pebbles: a pavement of them on dry plains, a few on other bare ground.
  float paved = at.stones * bare * level * (1.0 - at.sand) * (1.0 - at.salt) * (1.0 - at.mud);
  if (paved > 0.0) {
    float size = 0.16;
    for (int i = 0; i < 2; ++i) {
      float seen = 1.0 - smoothstep(0.15, 0.5, footM / size);
      if (seen <= 0.0) break;
      vec3 own;
      vec4 c = groundCell(p, size, radiusM, foot, vec3(0.0), salt + 10u + uint(i), own);
      // Fewer of them where the ground is less paved, and gathered in patches.
      float there = step(own.x, paved * (0.75 + 0.5 * g.broad.y)) * seen;
      float body = smoothstep(0.03, 0.12 + footM / size, c.x) * there;
      vec3 stone = mix(peak, high, 0.35 * own.y) * (0.6 + 0.75 * own.z);
      g.albedo = mix(g.albedo * (1.0 - 0.25 * there * (1.0 - body)), stone, 0.85 * body);
      slope -= body * (0.35 + 0.5 * own.y) * c.yzw * 2.2;
      g.bump += body * 0.12 * size * (1.0 - 3.0 * dot(c.yzw, c.yzw));
      size *= 0.3;
    }
    // Unresolved they darken the ground a little: their own shade.
    g.albedo *= 1.0 - 0.08 * paved;
  }

  // Seams that part the ground into polygons: a dried lake's salt and mud, frozen ground's troughs, a lava crust's
  // cooling cracks.
  float crusted = at.crust * level;
  float frozen = at.frost * level * (1.0 - g.layers.rock) * (1.0 - at.salt);
  for (int i = 0; i < 4; ++i) {
    float share = i == 0 ? at.salt : i == 1 ? at.mud : i == 2 ? frozen : crusted;
    if (share <= 0.0) continue;
    float size = i == 0 ? 1.7 : i == 1 ? 0.14 : i == 2 ? 12.0 : 2.6;
    float wide = i == 0 ? 0.05 : i == 1 ? 0.045 : i == 2 ? 0.05 : 0.018;  // a seam's half width, cells
    if (footM > 1.5 * size) continue;
    float seen = share * (1.0 - smoothstep(0.4, 1.5, footM / size));
    vec4 bend = groundNoise(p, 0.8 * size, radiusM, foot, salt + 20u + uint(i));
    vec3 own;
    vec4 c = groundCell(p, size, radiusM, foot, 0.1 * bend.yzw * 0.8 * size / radiusM, salt + 24u + uint(i), own);
    float cells = footM / size;
    float seam = groundSeam(c.x, wide * (0.7 + 0.6 * bend.x), cells);
    // The ground's turn beside a seam: down into a crack or a trough, up onto a ridge of salt.
    float bank = seen * smoothstep(3.0 * wide + cells, wide, c.x) * saturate(1.5 - cells / wide);
    vec3 away = c.yzw / max(length(c.yzw), 1e-4);
    if (i == 0) {
      g.tone *= (1.0 + 0.3 * seen * seam) * (1.0 + seen * 0.14 * (own.x - 0.5));
      slope += 0.45 * bank * (1.0 - seam) * away;
      g.bump += seen * 0.06 * seam;
    } else {
      float tone = mix(1.0, i == 3 ? 0.35 : 0.5, seen * seam) * (1.0 + seen * 0.16 * (own.x - 0.5));
      if (i == 1) g.tone *= tone; else g.albedo *= tone;
      slope -= (i == 2 ? 0.35 : 0.6) * bank * away;
      // Mud's plates curl up at their edges.
      if (i == 1) slope += 0.35 * seen * (1.0 - seam) * smoothstep(0.15, 0.4, length(c.yzw)) * away;
      g.bump -= seen * seam * (i == 2 ? 0.25 : i == 1 ? 0.02 : 0.08);
    }
  }
  // A lava crust's ropes, wrinkled across its flow in some of its lobes, and clinker where it broke up.
  if (at.crust > 0.0) {
    float ropy = at.crust * smoothstep(0.05, 0.3, g.broad.y) * (1.0 - smoothstep(0.25, 0.5, steep));
    if (ropy > 0.0 && footM < 0.15) {
      vec3 way = at.rise + 0.5 * g.broad.y * cross(n, at.rise) + 0.02 * at.wind;
      way = normalize(way - n * dot(way, n) + 1e-5 * at.wind);
      vec2 r = groundRipples(p, n, 0.17, radiusM, foot, way, salt + 30u, kFineRipples);
      slope += ropy * 0.5 * r.y * way;
      g.albedo *= 1.0 + 0.12 * ropy * r.x;
    }
  }

  // Loose sand: smooth, its ripples across the wind.
  if (at.sand > 0.0) {
    vec3 sand = mix(high * (0.96 + 0.05 * g.broad.y), g.albedo, 0.25);
    g.albedo = mix(g.albedo, sand, at.sand);
    g.slope *= 1.0 - 0.85 * at.sand;
    g.bump *= 1.0 - 0.85 * at.sand;
    g.rough = mix(g.rough, 0.005, at.sand);
    float lies = at.sand * (1.0 - smoothstep(0.5, 0.62, steep));  // a slip face avalanches, and has none
    if (lies > 0.0) {
      // None on patches where the wind is too weak to drive the sand.
      float blown = smoothstep(-0.3, -0.12, g.broad.y);
      vec2 fine = blown * groundRipples(p, n, 0.13, radiusM, foot, at.wind, salt + 40u, kFineRipples);
      float far = mix(1.1, 2.8, at.thin);
      vec2 large = groundRipples(p, n, far, radiusM, foot, at.wind, salt + 41u, kWideRipples);
      // Coarse grain gathers in patches where the air is thick; in thin air they lie everywhere, here higher, there
      // lower.
      float held = mix(smoothstep(0.05, 0.45, g.broad.x), mix(0.5, 1.0, smoothstep(-0.35, 0.35, g.broad.x)), at.thin);
      slope += lies * (0.21 * fine.y + 0.24 * held * large.y) * at.wind;
      g.albedo *= 1.0 + lies * (0.05 * fine.x + 0.07 * held * large.x);
      g.bump += lies * (0.004 * fine.x + 0.035 * far * held * large.x);
    }
  }

  // Craters, from 160 m across to a step's width: each size at most 3.8% of the ground.
  if (at.impacts > 0.0) {
    float across = 300.0;
    for (int i = 0; i < 8; ++i) {
      if (footM > 0.12 * across) { across *= 0.4; continue; }
      vec4 c = groundCrater(p, across, radiusM, foot, at.impacts, salt + 50u + 2u * uint(i));
      slope += level * c.yzw / radiusM;
      if (across < 10.0) g.bump += level * c.x;
      across *= 0.4;
    }
  }

  // Ice under wind: scoured blue in patches, smooth but for its ripples.
  if (at.ice > 0.0) {
    float scoured = at.ice * smoothstep(0.0, 0.3, g.broad.x + 0.4 * g.broad.y) * (1.0 - smoothstep(0.3, 0.6, steep));
    if (scoured > 0.0) {
      vec2 r = groundRipples(p, n, 0.22, radiusM, foot, at.wind, salt + 60u, kFineRipples);
      g.albedo = mix(g.albedo, high * vec3(0.55, 0.72, 0.85), scoured);
      g.slope *= 1.0 - 0.8 * scoured;
      slope = mix(slope, 0.18 * r.y * at.wind, scoured);
      g.bump *= 1.0 - 0.8 * scoured;
    }
  }

  // Along the ground, none steeper than loose ground lies.
  slope -= n * dot(slope, n);
  float most = length(slope);
  slope *= min(1.0, 1.4 / max(most, 1e-6));
  g.slope += slope;
}

#endif
