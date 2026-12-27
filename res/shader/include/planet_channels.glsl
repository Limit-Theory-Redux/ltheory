// A terrain world's river valleys (PlanetDrainage, PlanetChannelMap), carved into its ground by every reader of
// its height (the far body's bake, the terrain's patches, the readback) alike. The includer declares
// `uniform sampler2D drainage;`: one texel a drainage cell, the faces' n x n cells stacked (face 0's rows first),
// each texel x its channel's bed (`h`) at its centre, y the bed where it ends, z its valley's half-width (radians;
// 0 for none) and w the cell its channel runs to (-1 for none), its fraction how flat the land round it lies (0..1);
// then as many rows again of the cells' water (`channelWater`). The includer declares `ocean` too (above 0 with seas).
//
// A point looks for channels in the cells round it, a channel the segment from its cell's centre to the next's
// (Génevaux et al. 2013's river primitives, a skeleton with a profile across it). Across a valley's half-width the
// ground is replaced by its profile: a floor at the bed and walls rising to the ground as it stands, never above it,
// so the valley ends where its walls meet the ground, with no seam. Where the bed lies over the ground, it is filled
// up to it as sediment would, sloping down over the valley's whole width. Its
// floor is a floodplain: the reader fades the ground's finer detail out across it (`plain`), as sediment buries it,
// so the floor lies flat on its bed and a floor near its sea's level never dips under it. The
// channels bend between their cells' centres (the place it is measured from is moved along each axis of its face,
// by noise, the move nought at each cell's centre and edge and near the faces' edges), so the rivers meander instead
// of running the grid's eight ways, and still run through every centre the map was solved at.
// A canyon's walls are steep, and a float on the sphere resolves no better than a third of a metre on an Earth: a
// distance found from one climbs them in steps. A cell's centre lies along a vector of whole numbers
// (`channelWhole`), whose products with a point's high part (`PlanetPoint`, 12 bits) are exact, so every distance
// is found from such products and small remainders. Needs planet_height first.
// Design: doc/script/planets.md (Drainage)

// The share of a valley's half-width its floor takes, and the share out to which the floor's smoothness fades up its
// walls: x where the land is steep, y on flat land.
const vec2 kChannelFloor = vec2(0.2, 0.42);
const vec2 kChannelPlain = vec2(0.5, 0.62);
const float kChannelWander = 0.09;  // and by how much its shorter bends, a quarter of a cell long, move it
const float kChannelMeander = 0.3;  // how far (in cells) a channel bends from the line between its cells' centres

// Face `f`'s (0..5, as PlanetHeight.FACES from 1) look and up.
void channelFace(int f, out vec3 look, out vec3 up) {
  up = vec3(0.0, 1.0, 0.0);
  if (f == 0) {
    look = vec3(1.0, 0.0, 0.0);
  } else if (f == 1) {
    look = vec3(-1.0, 0.0, 0.0);
  } else if (f == 2) {
    look = vec3(0.0, 1.0, 0.0);
    up = vec3(0.0, 0.0, -1.0);
  } else if (f == 3) {
    look = vec3(0.0, -1.0, 0.0);
    up = vec3(0.0, 0.0, 1.0);
  } else if (f == 4) {
    look = vec3(0.0, 0.0, 1.0);
  } else {
    look = vec3(0.0, 0.0, -1.0);
  }
}

// The face a direction lies on (its largest axis).
int channelFaceOf(vec3 d) {
  vec3 a = abs(d);
  if (a.x >= a.y && a.x >= a.z) return d.x > 0.0 ? 0 : 1;
  if (a.y >= a.z) return d.y > 0.0 ? 2 : 3;
  return d.z > 0.0 ? 4 : 5;
}

// The direction at `g` (in cells, from the face's corner) over face `f`'s plane; past its edges, on the faces
// beyond.
vec3 channelDir(vec3 look, vec3 up, vec3 right, vec2 g, float n) {
  vec2 xy = g * (2.0 / n) - 1.0;
  return normalize(look + right * xy.x - up * xy.y);
}

// The cell a direction lies in: its face and its column and row.
ivec3 channelCell(vec3 d, int n) {
  int f = channelFaceOf(d);
  vec3 look, up;
  channelFace(f, look, up);
  vec3 right = normalize(cross(up, look));
  float t = dot(d, look);
  vec2 g = (vec2(dot(d, right), -dot(d, up)) / t + 1.0) * 0.5 * float(n);
  ivec2 ij = clamp(ivec2(floor(g)), ivec2(0), ivec2(n - 1));
  return ivec3(f, ij);
}

// A vector of whole numbers through a cell's centre (`n` times the face's look and the centre's place over it).
vec3 channelWhole(ivec3 c, int n) {
  vec3 look, up;
  channelFace(c.x, look, up);
  vec2 k = vec2(2 * c.yz + 1 - n);
  return float(n) * look + k.x * cross(up, look) - k.y * up;
}

// An exact sum's value, which the compiler may not fold into the small terms round it (`planetFraction`): never
// near the bound.
vec3 channelExact(vec3 x) {
  return min(x, vec3(1e6));
}

// Where `p` lies from the direction of `whole` (`channelWhole`), over the plane that touches the sphere there
// (radians).
vec3 channelFrom(vec3 whole, PlanetPoint p) {
  vec3 across = channelExact(cross(whole, p.hi)) + cross(whole, p.lo);
  return cross(across, whole) / (dot(whole, whole) * length(p.hi + p.lo));
}

// Where a point lies among the drainage cells.
struct ChannelPlace {
  int n;            // cells a face's side
  vec3 look, up, right; // its face
  vec2 g;           // its place over the face (cells from its corner), as the channels bend
  ivec2 at;         // the cell it lies in, as they bend
  PlanetPoint bent; // the point they are measured from
  float foot;       // the footprint it is seen at (radians; 0: every detail): noise finer than it is left out
};

// Smooth noise at `pp` about nought (-1..1), `per` a radian, as far as a footprint of `foot` shows it.
float channelNoise(PlanetPoint pp, float per, vec3 from, float foot) {
  float seen = detailFade(foot, per);
  if (seen <= 0.0) return 0.0;
  vec3 cell, place;
  planetLattice(pp, per, from, cell, place);
  return seen * (2.0 * smoothNoiseAt(cell, place) - 1.0);
}

ChannelPlace channelPlace(PlanetPoint pp, float foot) {
  ChannelPlace o;
  o.foot = foot;
  o.n = textureSize(drainage, 0).x;
  float fn = float(o.n);
  vec3 p = pp.hi + pp.lo;
  int f = channelFaceOf(p);
  // Through locals: naga's Vulkan backend panics on a struct's member as an `out` argument.
  vec3 look, up;
  channelFace(f, look, up);
  o.look = look;
  o.up = up;
  o.right = cross(o.up, o.look);
  float ahead = dot(p, o.look);
  vec2 xy = vec2(dot(p, o.right), -dot(p, o.up)) / ahead;
  // Its cell, and its place from the cell's centre (in cells).
  ivec2 home = clamp(ivec2(floor((xy + 1.0) * 0.5 * fn)), ivec2(0), ivec2(o.n - 1));
  vec3 k = vec3(vec2(2 * home + 1 - o.n), 0.0);
  vec3 big = vec3(fn * vec2(dot(pp.hi, o.right), -dot(pp.hi, o.up)) - k.xy * dot(pp.hi, o.look), 0.0);
  vec2 rest = fn * vec2(dot(pp.lo, o.right), -dot(pp.lo, o.up)) - k.xy * dot(pp.lo, o.look);
  vec2 off = (channelExact(big).xy + rest) / (2.0 * ahead);
  // The bend: along each axis by noise, times a sine nought at the cells' centres and edges.
  float edge = 1.0 - max(abs(xy.x), abs(xy.y));
  float bend = kChannelMeander * smoothstep(0.0, 4.0 / fn, edge);
  vec2 wobble = vec2(channelNoise(pp, fn * 0.5, vec3(0.0), foot),
                     channelNoise(pp, fn * 0.5, vec3(31.7, 7.1, 19.3), foot));
  vec2 move = -bend * wobble * vec2(sin(TAU * off.y), sin(TAU * off.x));
  // And shorter bends between the centres, so no valley runs straight for long.
  wobble = vec2(channelNoise(pp, fn * 2.0, vec3(5.3, 83.1, 41.9), foot),
                channelNoise(pp, fn * 2.0, vec3(67.7, 13.9, 97.1), foot));
  move += kChannelWander * smoothstep(0.0, 4.0 / fn, edge) * smoothstep(0.03, 0.25, length(off)) * wobble;
  o.bent = PlanetPoint(pp.hi, pp.lo + (2.0 * ahead / fn) * (o.right * move.x - o.up * move.y));
  o.at = home + ivec2(floor(off + 0.5 + move));
  o.g = vec2(home) + 0.5 + off + move;
  return o;
}

ChannelPlace channelPlace(PlanetPoint pp) {
  return channelPlace(pp, 0.0);
}

// The cell `ij` from the corner of a place's face (past its edges, on the faces beyond).
ivec3 channelCellAt(ChannelPlace o, ivec2 ij) {
  if (min(ij.x, ij.y) >= 0 && max(ij.x, ij.y) < o.n) return ivec3(channelFaceOf(o.look), ij);
  return channelCell(channelDir(o.look, o.up, o.right, vec2(ij) + 0.5, float(o.n)), o.n);
}

// A cell's channel, and its water: x its lake's level (`h`; -1 for none, -2 in the sea), y the level that lake's floor
// reaches where it dries, z its river's half-width (radians; 0 for a dry bed), w the half-width of the bed its floods
// have swept.
vec4 channelOf(ivec3 c, int n) {
  return texelFetch(drainage, ivec2(c.y, c.x * n + c.z), 0);
}

vec4 channelWater(ivec3 c, int n) {
  return texelFetch(drainage, ivec2(c.y, (c.x + 6) * n + c.z), 0);
}

// A cell's own number.
float channelKey(ivec3 c, int n) {
  return float((c.x * n + c.z) * n + c.y);
}

// The lake whose cells take the most of a place's surroundings: its level, its floor's, and the share (0..1) of them
// its cells take, less any other lake's (level below 0: none); `open` that share of its cells under water, not dried.
// Its water lies where the ground, detail and all, is below its level and this share over `kLakeShore`. `rim`: how far
// (0..1) the ground there is held at `hold`: over its level, and between two lakes over the higher one's.
struct ChannelLake {
  float level, floorH, share, rim, hold, open;
};

const ChannelLake kNoLake = ChannelLake(-1.0, -1.0, 0.0, 0.0, -1.0, 0.0);

const float kLakeShore = 0.2;
const float kShoresPer[3] = float[3](1.0, 4.0, 16.0);  // the shores' bays: this many a radian for each cell of a side
const float kLakeMouth = 0.004;  // how deep into a lake a river's even floor runs on (`h`)
const float kLakeBank = 2e-5;  // how far over a lake's level the floors of the valleys it ends or feeds lie by it (`h`)
// How far a lake's floor sinks under the ground as it stands (`h`) from its shore to where its cells take most of the
// surroundings. The map knows a lake by cells tens of kilometres wide, whose ground, hills and all, it only just
// covers: left as it stands every hill would be an island, and the lake a cluster of ponds of one size.
const float kLakeSink = 7e-3;
const float kSeaMouth = 4e-5;  // how far under the sea's level (`h`) a river's last stretch lays down no more
const float kSeaShelf = 4e-4;  // how far under it (`h`) the sea's floor has its own relief again
const float kLakeRim = 3e-4;  // how far over its level the ground stands (at least) at that share (`h`)

// How far a lake's surroundings are drawn aside at a place (cells): noise at three lengths, so a shore the rim alone
// holds (its ground lying under the lake's level all round) has bays, not the straight edges of the map's cells. None
// at the cells' centres, where the map is exact.
vec2 channelShore(ChannelPlace o, PlanetPoint pp) {
  vec2 by = vec2(0.0);
  float deep = 0.5;
  for (int k = 0; k < 3; ++k) {
    float per = float(o.n) * kShoresPer[k];
    by += deep * vec2(channelNoise(pp, per, vec3(17.9, 61.3, 29.1), o.foot),
                      channelNoise(pp, per, vec3(53.7, 8.3, 83.9), o.foot));
    deep *= 0.45;
  }
  return by * smoothstep(0.05, 0.4, length(fract(o.g) - 0.5));
}

ChannelLake channelLake(ChannelPlace o, PlanetPoint pp) {
  vec2 g = o.g + channelShore(o, pp) - 0.5;
  ivec2 i0 = ivec2(floor(g));
  vec2 f = g - vec2(i0);
  vec4 water[4];
  float weight[4];
  float total = 0.0, mean = 0.0;
  for (int k = 0; k < 4; ++k) {
    ivec2 d = ivec2(k & 1, k >> 1);
    water[k] = channelWater(channelCellAt(o, i0 + d), o.n);
    weight[k] = water[k].x < 0.0 ? 0.0 : (d.x == 1 ? f.x : 1.0 - f.x) * (d.y == 1 ? f.y : 1.0 - f.y);
    total += weight[k];
    mean += weight[k] * water[k].x;
  }
  if (total <= 0.0) return kNoLake;
  mean /= total;
  // The lake that takes the most of the surroundings, by all its cells: where another takes over, both take as much and
  // neither has water. What holds them in rises from one's level to the other's on the way there.
  int best = 0;
  float share = 0.0, hold = 0.0;
  for (int k = 0; k < 4; ++k) {
    if (weight[k] <= 0.0) continue;
    float own = 0.0;
    for (int m = 0; m < 4; ++m) own += water[m].x == water[k].x ? weight[m] : 0.0;
    hold = max(hold, mix(mean, water[k].x, saturate(2.0 * own / total)));
    if (own > share) {
      share = own;
      best = k;
    }
  }
  float others = total - share;
  float open = -others;
  for (int k = 0; k < 4; ++k) open += water[k].x == water[best].x && water[k].y > 0.0 ? weight[k] : 0.0;
  // Halfway to another lake neither has water, and the ground between them stands over both.
  float clear = share - others;
  float rim = smoothstep(0.0, kLakeShore, total) * (1.0 - smoothstep(kLakeShore, 0.35, clear));
  return ChannelLake(water[best].x, abs(water[best].y), clear, rim, hold + kLakeRim, open);
}

// The ground `h` by a lake, its floor sunk away from the shore (`kLakeSink`), but where a channel's even floor
// (`plain`) runs out to it: a floor under water would be a pool with straight sides. No lower than the sea of a world
// with one.
float channelSunk(float h, ChannelLake lake, float plain) {
  // Steepest by the shore: a gentle start would leave a ring of ponds there.
  float shallow = 1.0 - saturate((lake.open - 0.25) / 0.4);
  float sunk = h - kLakeSink * (1.0 - shallow * shallow) * (1.0 - plain);
  return lake.level >= 0.5 ? max(sunk, min(h, 0.5 + 1e-4)) : sunk;
}

// The ground `h` (its detail with it) by a lake: where it falls lower round the lake's cells than the lake's level (the
// map knows it at the cells' centres alone), a rim holds the water in, open where a channel's even floor (`plain`)
// passes.
float channelRim(float h, ChannelLake lake, float plain) {
  return lake.rim > 0.0 ? h + max(lake.hold - h, 0.0) * lake.rim * (1.0 - plain) : h;
}

// The carved ground `h` with its detail `detail` by a lake: the rim holds up what the detail digs out of it below the
// height it holds, and leaves ground with no detail as it lies.
float channelRimDetail(float h, float detail, ChannelLake lake, float plain) {
  float with = h + detail;
  return lake.rim > 0.0 ? with + max(min(h, lake.hold) - with, 0.0) * lake.rim * (1.0 - plain) : with;
}

// The ground `h`, its detail with it, where a closed lake has dried: from its water up to its old floor's level it
// flattens into a playa. The last step of every reader's height, after its detail and the lake's rim, so its shore
// keeps the ground's own bays and islands, and the ground runs on through the water's level without a step.
float channelPlaya(float h, ChannelLake lake) {
  float dries = lake.floorH - lake.level;
  if (lake.level < 0.0 || dries <= 0.0) return h;
  float t = (h - lake.level) / dries;
  if (t <= 0.0 || t >= 1.0) return h;
  return mix(h, lake.level + dries * t * t * t, smoothstep(kLakeShore, 0.35, lake.share));
}

// How deep a lake's water stands over the ground `h` (`h`; below 0 for the ground over it, -1 for no lake): toward the
// end of the lake's surroundings the ground counts as standing higher, so what lies low by the water ends softly there.
float channelLakeDepth(float h, ChannelLake lake) {
  if (lake.level < 0.0 || lake.share < kLakeShore) return -1.0;
  float depth = lake.level - h;
  return depth > 0.0 ? depth : depth - kLakeRim * (1.0 - smoothstep(kLakeShore, 0.45, lake.share));
}

// The river nearest a point: how far the point lies outside its water's edge (radians; below 0 in it) and its
// half-width there, and the same of its bed (`beside`, `bed`). `wide` 0: a dry bed; both 0: none near.
struct ChannelRiver {
  float outside, wide, beside, bed;
};

// The half-widths a share `s` of the way from a cell to the next: a small river does not widen to the great one it
// joins.
vec2 channelWide(vec2 from, vec2 to, float s) {
  return to.y > 0.0 ? mix(from, min(to, 1.5 * from), s) : from;
}

const ChannelRiver kNoRiver = ChannelRiver(1e3, 0.0, 1e3, 0.0);

// Two bands near a point as one (x how far the point lies outside its edge, y its half-width): both together, so
// neither is ever narrower for the other, joined by an even bank. A band of no width gives way.
vec2 channelJoin(vec2 a, vec2 b) {
  if (a.y <= 0.0) return b;
  if (b.y <= 0.0) return a;
  float round0 = min(a.y, b.y);
  float t = saturate(0.5 + 0.5 * (a.x - b.x) / round0);
  return vec2(mix(a.x, b.x, t) - round0 * t * (1.0 - t), mix(a.y, b.y, t));
}

// Two rivers near a point as one: their waters joined, and their beds.
ChannelRiver channelMeet(ChannelRiver a, ChannelRiver b) {
  vec2 water = channelJoin(vec2(a.outside, a.wide), vec2(b.outside, b.wide));
  vec2 bed = channelJoin(vec2(a.beside, a.bed), vec2(b.beside, b.bed));
  return ChannelRiver(water.x, water.y, bed.x, bed.y);
}

// What frays a river's banks: noise at six lengths (this many a radian for each cell of a face's side: whole powers of
// two, as `planetLattice` wants).
const int kBends = 6;
const float kBendsPer[6] = float[6](2.0, 8.0, 32.0, 128.0, 1024.0, 8192.0);
const float kBendsReach = 0.06;  // how far each moves a bank at most, in its own lengths

struct ChannelBends {
  vec3 by[6];   // how far a place is moved by each (its lengths)
  bool made;
};

void channelBends(ChannelPlace o, PlanetPoint pp, inout ChannelBends bends) {
  if (bends.made) return;
  bends.made = true;
  for (int k = 0; k < kBends; ++k) {
    float per = float(o.n) * kBendsPer[k];
    bends.by[k] = vec3(0.0);
    // (None that moves a place by less than a tenth of a pixel.)
    if (kBendsReach / per < 0.1 * o.foot) continue;
    vec2 by = vec2(channelNoise(pp, per, vec3(11.3, 47.9, 5.7), 0.0),
                   channelNoise(pp, per, vec3(73.1, 2.9, 38.3), 0.0));
    bends.by[k] = o.right * by.x - o.up * by.y;
  }
}

// How far a place is moved for a river of half-width `wide` (radians): too gently to break the river up.
vec3 channelBend(ChannelPlace o, ChannelBends bends, float wide) {
  vec3 move = vec3(0.0);
  for (int k = 0; k < kBends; ++k) move += bends.by[k] * min(kBendsReach / (float(o.n) * kBendsPer[k]), 1.2 * wide);
  return move;
}

// The share of its half-width a valley takes at a place, `x` where the land is steep and `y` on flat land: its sides
// run out in spurs and in again in bays, by noise a quarter of a cell long on steep land and shorter ones too on flat
// land.
vec2 channelSides(ChannelPlace o, PlanetPoint pp) {
  vec3 from = vec3(23.9, 59.3, 3.1);
  float n = float(o.n), great = 0.5 + 0.5 * channelNoise(pp, n * 4.0, from, o.foot);
  float ragged = 0.58 * great + 0.27 * (0.5 + 0.5 * channelNoise(pp, n * 16.0, from, o.foot))
               + 0.15 * (0.5 + 0.5 * channelNoise(pp, n * 64.0, from, o.foot));
  return vec2(mix(0.65, 1.0, great), mix(0.3, 1.0, smoothstep(0.2, 0.8, ragged)));
}

// A channel's valley `s` of the way from its cell `cell` to the next, `next` (`channelOf`): its half-width there
// (radians), its floor's share of it, that its smoothness fades out to, and how flat the land is.
struct ChannelValley {
  float wide, even, plain, flatness;
};

ChannelValley channelValley(vec4 cell, vec4 next, float s, vec2 sides) {
  float level = fract(cell.w), wide = cell.z;
  if (next.z > 0.0) {
    level = mix(level, fract(next.w), s);
    wide = mix(wide, clamp(next.z, 0.5 * wide, 1.5 * wide), s);
  }
  return ChannelValley(wide * mix(sides.x, sides.y, level), mix(kChannelFloor.x, kChannelFloor.y, level),
                       mix(kChannelPlain.x, kChannelPlain.y, level), level);
}

// A river's meanders: how far its middle lies aside of the line it follows, `t` along that (radians), and how fast that
// changes (y). A bend every thirteen of its widths or so and long swings of five such, their belt some 16 widths across
// at most (Williams 1986), as far as its valley's floor has `room`; each reach's bends wider or tighter by chance
// (`key`, a whole number). Round: a sine whose crests are broadened (`kMeanderRound`), so its tightest bends turn on
// about two widths. Along the line, so a river never crosses or breaks off from itself.
const float kMeanderLength = 13.0;
const float kMeanderRound = 0.15;
vec2 channelMeander(float t, float width, float room, float key) {
  float len = kMeanderLength * width;
  float at = t / (2.6 * len), k = floor(at);
  vec3 by = mix(cellHash(vec3(k, key, 3.0), 5500u), cellHash(vec3(k + 1.0, key, 3.0), 5500u),
                smoothstep(0.0, 1.0, at - k));
  float small = 3.0 * width * (0.25 + 0.75 * by.y), great = 4.5 * width * (0.4 + 0.6 * by.z);
  float fits = min(1.0, max(room, 0.0) / (7.5 * width));
  // (The key small: added to a cell's whole number an angle would go in steps, and the banks with it.)
  float p = TAU * t / len + 2.0 * by.x, b = TAU * t / (5.3 * len) + 1.25 * by.y + mod(key, 97.0);
  // `p` is `a` less its broadening: solved by two of Newton's steps.
  float a = p + kMeanderRound * sin(2.0 * p);
  for (int i = 0; i < 2; ++i) a -= (a - kMeanderRound * sin(2.0 * a) - p) / (1.0 - 2.0 * kMeanderRound * cos(2.0 * a));
  float turn = 1.0 / (1.0 - 2.0 * kMeanderRound * cos(2.0 * a));
  return fits * vec2(small * sin(a) + great * sin(b), TAU / len * (small * cos(a) * turn + great * cos(b) / 5.3));
}

// The way (as long as its channel) the channel of a cell runs on from its centre `b`: its texel `cell`; where it has
// none on along the one that brought it, `ab`.
vec3 channelOnward(vec4 cell, vec3 b, vec3 ab, int n) {
  if (cell.z <= 0.0 || cell.w < 0.0) return ab;
  int to = int(floor(cell.w));
  return channelFrom(b, planetPoint(channelWhole(ivec3(to / (n * n), to % n, (to / n) % n), n)));
}

// `aside` (`channelMeander`'s) turned over the last `reach` of a channel, `left` before its end, into the next one's
// way, `slope` off its own: where the two meet the river has no corner.
vec2 channelTurned(vec2 aside, float left, float reach, float slope) {
  float u = left / reach;
  return u < 1.0 ? aside + slope * vec2(-left * (1.0 - u) * (1.0 - u), (1.0 - u) * (1.0 - 3.0 * u)) : aside;
}

// The river of the channel `ab` from a cell's centre (`up` over it), its place `aq` from there, `s` of the way along
// it: `from` and `to` the two cells' water (`channelWater`), `key` the cell's own number, `onward` the next channel's
// way. It narrows to nothing toward a lake's cell, from one alike. `off` how far the place lies from the river's
// middle.
ChannelRiver channelRiver(ChannelPlace o, PlanetPoint pp, inout ChannelBends bends, vec3 up, vec3 ab, vec3 aq, float s,
                          vec4 from, vec4 to, ChannelValley valley, float key, vec3 onward, out float off) {
  vec2 wide = channelWide(from.zw, to.zw, s);
  if (to.x >= 0.0) wide *= 1.0 - smoothstep(0.5, 0.9, s);
  if (from.x >= 0.0) wide *= smoothstep(0.1, 0.5, s);
  off = length(aq - s * ab);
  if (wide.y <= 0.0) return kNoRiver;
  channelBends(o, pp, bends);
  // (Over the plane the channel lies in, not the face's: what stands out of it would count as distance.)
  vec3 q = channelBend(o, bends, wide.y);
  q += aq - up * (dot(q, up) / dot(up, up));
  float at = clamp(dot(q, ab) / dot(ab, ab), 0.0, 1.0), len = length(ab);
  // (Its line's ends lie on the cells' centres, where the next channel's begin.)
  float width = max(2.0 * from.z, from.w);
  float ends = clamp(1.2 * kMeanderLength * width / len, 0.02, 0.2), room = valley.even * valley.wide - wide.y;
  vec3 left = normalize(cross(up, ab));
  float slope = clamp(dot(onward, left) * len / max(dot(onward, ab), 1e-3 * len * len), -1.5, 1.5);
  float reach = min(10.0 * width, 0.4 * len);
  vec2 aside = channelMeander(at * len, width, room, key) * smoothstep(0.0, ends, min(at, 1.0 - at));
  aside = channelTurned(aside, (1.0 - at) * len, reach, slope);
  // From there a step toward the bend's nearest point, so a tight bend is as round and as wide as the river.
  float away = dot(q - at * ab, left) - aside.x;
  at = clamp(at + clamp(away * aside.y / (1.0 + aside.y * aside.y), -2.0 * width, 2.0 * width) / len, 0.0, 1.0);
  aside = channelMeander(at * len, width, room, key) * smoothstep(0.0, ends, min(at, 1.0 - at));
  aside = channelTurned(aside, (1.0 - at) * len, reach, slope);
  vec3 from0 = q - at * ab - aside.x * left;
  vec3 along = (normalize(ab) + aside.y * left) / sqrt(1.0 + aside.y * aside.y);
  off = at > 0.0 && at < 1.0 ? length(from0 - dot(from0, along) * along) : length(from0);
  return ChannelRiver(off - wide.x, wide.x, off - wide.y, wide.y);
}

// How even a valley's floor lies: the share (0..1) of the ground's finer detail its sediment buries, `across` the
// valley from its middle (its half-widths) and `bent` from its river (radians), whose water is `wet` in half-width (0 a
// dry one), with its bed at `bed` (`h`). Away from its river a wide floor keeps some of the ground's own rise and fall,
// as old channels and levees leave, but not so near the sea's level that it would dip under it.
float channelEven(ChannelValley valley, float across, float bent, float wet, float bed) {
  float loose = wet > 0.0 ? 0.3 * valley.flatness * smoothstep(3.0, 14.0, bent / wet) : 0.0;
  if (ocean > 0.0) loose *= smoothstep(2e-4, 1.5e-3, bed - 0.5);
  return (1.0 - loose) * (1.0 - smoothstep(valley.even, valley.plain, across));
}

// The ground `h` at the direction `pp` (unit) with its valleys carved; `carve` 0 leaves it as it stands. `lake` the
// lake there and `river` the river. A reader that adds detail holds the lake's rim against it (`channelRimDetail`), and
// flattens its playa last (`channelPlaya`).
float planetChanneled(float h, PlanetPoint pp, float carve, out float plain, out ChannelLake lake,
                      out ChannelRiver river) {
  plain = 0.0;
  lake = kNoLake;
  river = kNoRiver;
  if (carve <= 0.0) return h;
  ChannelPlace o = channelPlace(pp);
  int n = o.n;
  lake = channelLake(o, pp);
  float shore = 0.0;  // how near a lake's water may stand
  if (lake.level >= 0.0) {
    shore = smoothstep(0.0, kLakeShore, lake.share);
    h = channelRim(h, lake, 0.0);
  }
  // Within a lake its channels run on under water, uncarved, and the ground's detail comes back with its depth; and
  // by its shore, whatever its depth: where only the detail's hollows hold water, an even floor would stand over them
  // as a causeway, and farther in over the sunk floor.
  float under = smoothstep(0.0, kLakeMouth, channelLakeDepth(h, lake));
  if (lake.level >= 0.0) under = max(under, smoothstep(kLakeShore, 0.32, lake.share));
  float carved = h;
  vec2 fill = vec2(0.0);  // how far the channels fill the ground up, by how near each is, and those weights
  ChannelBends bends;
  bends.made = false;
  vec2 sides = channelSides(o, pp);
  // Rivers lay their floors out as far as the sea's coast, sloping down to it; past it, and in the bays they meet on
  // their way, the ground lies as it stands. That coast swings in and out as the valleys' sides do, but at the cells'
  // centres, where the map is exact.
  float ashore = 1.0, offshore = 1.0, estuary = 1.0, low = 1e3;
  if (ocean > 0.0) {
    float between = smoothstep(0.05, 0.3, length(fract(o.g) - 0.5));
    float coast = h - 0.5 + 6e-4 * (sides.y - 0.65) * between;
    ashore = smoothstep(-kSeaMouth, 0.0, coast);
    offshore = 1.0 - smoothstep(0.0, kSeaShelf, -coast);
    estuary = 1.0 - smoothstep(0.0, kLakeMouth, 0.5 - h);
    low = 0.5 + 2e-5 + 6.0 * max(coast, 0.0) + 0.02 * (1.0 - between);
  }
  for (int dj = -1; dj <= 1; ++dj) {
    for (int di = -1; di <= 1; ++di) {
      ivec3 c = channelCellAt(o, o.at + ivec2(di, dj));
      vec4 cell = channelOf(c, n);
      if (cell.z <= 0.0 || cell.w < 0.0) continue;
      int to = int(floor(cell.w));
      ivec3 next = ivec3(to / (n * n), to % n, (to / n) % n);
      vec3 a = channelWhole(c, n);
      vec3 b = channelWhole(next, n);
      vec3 ab = channelFrom(a, planetPoint(b));
      vec3 aq = channelFrom(a, o.bent);
      float s = clamp(dot(aq, ab) / dot(ab, ab), 0.0, 1.0);
      vec4 after = channelOf(next, n);
      ChannelValley valley = channelValley(cell, after, s, sides);
      float across = length(aq - s * ab) / valley.wide;
      if (across >= 1.0) continue;
      float bent;
      vec4 from = channelWater(c, n), into = channelWater(next, n);
      river = channelMeet(river, channelRiver(o, pp, bends, a, ab, aq, s, from, into, valley, channelKey(c, n),
                                              channelOnward(after, b, ab, n), bent));
      float bed = mix(cell.x, cell.y, s);
      // A valley that ends or begins at the lake lays its floor out just over the water, so only its river and what the
      // ground's own relief sinks lie under it; it passes any other lake over its level.
      bool ends = shore > 0.0 && (from.x == lake.level || into.x == lake.level);
      bed = mix(bed, ends ? lake.level + kLakeBank : max(bed, lake.level), shore);
      float reach = 1.0 - smoothstep(valley.even, 1.0, across);
      carved = min(carved, mix(h, bed, reach));
      float weight = (1.0 - across) * (1.0 - across) / (across * across + 1e-6);
      fill += weight * vec2(ashore * max(min(bed, low) - h, 0.0) * reach, 1.0);
      // By the river it lies even down into the sea: its estuary.
      float mouth = from.w > 0.0 ? 1.0 - smoothstep(2.0, 6.0, bent / from.w) : 0.0;
      float bare = (1.0 - under) * max(offshore, mouth * estuary);
      plain = max(plain, bare * channelEven(valley, across, bent, from.w, bed));
    }
  }
  if (fill.x > 0.0) {
    float up = fill.x / fill.y;
    // Down to a lake's shore, no steeper than twice as its ground.
    up = mix(up, min(up, 2.0 * max(h - lake.level, 0.0)), shore);
    carved += up;
  }
  carved = channelRim(carved, lake, plain);
  return lake.level >= 0.0 ? channelSunk(carved, lake, plain) : carved;
}

float planetChanneled(float h, PlanetPoint pp, float carve, out float plain) {
  ChannelLake lake;
  ChannelRiver river;
  return planetChanneled(h, pp, carve, plain, lake, river);
}

// A place's way to the channel of one of the cells round it: the cell, the one it runs to, and their texels; both
// centres (`channelWhole`); the channel and the place from its start (radians), how far along it the place lies (0..1);
// its valley there, and how far across it the place lies (its half-widths: 1 and more outside it, or no channel).
struct ChannelReach {
  ivec3 c, next;
  vec4 cell, after;
  vec3 a, b, ab, aq;
  float s, across;
  ChannelValley valley;
};

// The `k`-th (0..8, by rows) of the cells round the place `o`, `sides` its `channelSides`.
ChannelReach channelReach(ChannelPlace o, int k, vec2 sides) {
  int n = o.n;
  ChannelReach r;
  r.c = channelCellAt(o, o.at + ivec2(k % 3 - 1, k / 3 - 1));
  r.cell = channelOf(r.c, n);
  r.next = ivec3(0);
  r.after = vec4(0.0);
  r.a = vec3(0.0);
  r.b = vec3(0.0);
  r.ab = vec3(0.0);
  r.aq = vec3(0.0);
  r.s = 0.0;
  r.across = 1.0;
  r.valley = ChannelValley(0.0, 0.0, 0.0, 0.0);
  if (r.cell.z <= 0.0 || r.cell.w < 0.0) return r;
  int to = int(floor(r.cell.w));
  r.next = ivec3(to / (n * n), to % n, (to / n) % n);
  r.a = channelWhole(r.c, n);
  r.b = channelWhole(r.next, n);
  r.ab = channelFrom(r.a, planetPoint(r.b));
  r.aq = channelFrom(r.a, o.bent);
  r.s = clamp(dot(r.aq, r.ab) / dot(r.ab, r.ab), 0.0, 1.0);
  r.after = channelOf(r.next, n);
  r.valley = channelValley(r.cell, r.after, r.s, sides);
  r.across = length(r.aq - r.s * r.ab) / r.valley.wide;
  return r;
}

// The river nearest a point alone (as `planetChanneled` finds it), and how even its valley's floor lies there
// (`channelEven`; under a lake's or the sea's water aside). Seen at a footprint of `foot` (radians; 0: every detail);
// `thin` leaves out the rivers that would take no more of it than `kRiverLeast`'s first share, and narrows them from
// its second on.
const vec2 kRiverLeast = vec2(0.02, 0.05);
ChannelRiver planetRiver(PlanetPoint pp, float foot, bool thin, out float plain) {
  plain = 0.0;
  ChannelPlace o = channelPlace(pp, foot);
  int n = o.n;
  ChannelRiver river = kNoRiver;
  ChannelBends bends;
  bends.made = false;
  vec2 sides = channelSides(o, pp);
  // First which of the cells round it have a valley here, a bit each, then the rivers of those: a GPU shades many
  // pixels in step, and pixels that find theirs in different cells would each wait for the others'.
  int found = 0;
  for (int k = 0; k < 9; ++k) {
    ChannelReach r = channelReach(o, k, sides);
    if (r.across < 1.0) found |= 1 << k;
  }
  for (int left = 0; left < 9; ++left) {
    if (found == 0) break;
    int k = findLSB(found);
    found &= found - 1;
    ChannelReach r = channelReach(o, k, sides);
    float bent = length(r.aq - r.s * r.ab);
    vec4 from = channelWater(r.c, n);
    // (A river is up to half as wide again at its channel's end.)
    float shown = 1.0;
    if (thin && foot > 0.0) shown = smoothstep(kRiverLeast.x, kRiverLeast.y, 3.0 * max(from.z, from.w) / foot);
    if (shown > 0.0) {
      ChannelRiver one = channelRiver(o, pp, bends, r.a, r.ab, r.aq, r.s, from, channelWater(r.next, n), r.valley,
                                      channelKey(r.c, n), channelOnward(r.after, r.b, r.ab, n), bent);
      one.outside += (1.0 - shown) * one.wide;
      one.beside += (1.0 - shown) * one.bed;
      one.wide *= shown;
      one.bed *= shown;
      river = channelMeet(river, one);
    }
    plain = max(plain, channelEven(r.valley, r.across, bent, from.w, mix(r.cell.x, r.cell.y, r.s)));
  }
  // By a lake's shore the ground's own relief comes back, as in `planetChanneled`.
  if (plain > 0.0) {
    ChannelLake lake = channelLake(o, pp);
    if (lake.level >= 0.0) plain *= 1.0 - smoothstep(kLakeShore, 0.32, lake.share);
  }
  return river;
}

ChannelRiver planetRiver(PlanetPoint pp) {
  float plain;
  return planetRiver(pp, 0.0, false, plain);
}

// The signed distance (radians) to the lava of a lava world's rivers and lakes at `pp`, of height `h`: `lake` and
// `river` those there (`planetChanneled`). Past a river's valley, how far it lies from the line it follows, growing
// faster than that toward a cell's width, past which no river is looked for.
float channelLava(PlanetPoint pp, float h, float carve, ChannelLake lake, ChannelRiver river) {
  if (carve <= 0.0) return 1.0;
  float depth = channelLakeDepth(h, lake);
  float o = depth > -1.0 ? -0.45 * depth : 1.0;
  if (river.wide > 0.0) return min(o, river.outside);
  ChannelPlace at = channelPlace(pp);
  int n = at.n;
  float cellWide = 1.4 / float(n);
  for (int dj = -1; dj <= 1; ++dj) {
    for (int di = -1; di <= 1; ++di) {
      ivec3 c = channelCellAt(at, at.at + ivec2(di, dj));
      vec4 cell = channelOf(c, n);
      float wide = channelWater(c, n).z;
      if (wide <= 0.0 || cell.w < 0.0) continue;
      int to = int(floor(cell.w));
      vec3 a = channelWhole(c, n);
      vec3 ab = channelFrom(a, planetPoint(channelWhole(ivec3(to / (n * n), to % n, (to / n) % n), n)));
      vec3 aq = channelFrom(a, at.bent);
      float off = length(aq - clamp(dot(aq, ab) / dot(ab, ab), 0.0, 1.0) * ab);
      o = min(o, off - wide + 0.25 * smoothstep(0.35, 1.0, off / cellWide));
    }
  }
  return o;
}

// The share of a pixel `foot` wide (radians) that a band of half-width `wide` covers whose edge lies `outside` it:
// a band thinner than a pixel fades instead of flickering.
float channelCover(float outside, float wide, float foot) {
  if (wide <= 0.0) return 0.0;
  float d = outside + wide;
  return saturate((min(wide, d + 0.5 * foot) - max(-wide, d - 0.5 * foot)) / foot);
}
