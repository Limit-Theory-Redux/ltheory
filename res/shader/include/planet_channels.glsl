// A terrain world's river valleys (PlanetDrainage, PlanetChannelMap), carved into its ground by every reader of
// its height (the far body's bake, the terrain's patches, the readback) alike. The includer declares
// `uniform sampler2D drainage;`: one texel a drainage cell, the faces' n x n cells stacked (face 0's rows first),
// each texel x its channel's bed (`h`) at its centre, y the bed where it ends, z its valley's half-width (radians;
// 0 for none) and w the cell its channel runs to (-1 for none); then as many rows again of the cells' water
// (`channelWater`).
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

const float kChannelFloor = 0.2;    // the share of a valley's half-width its floor takes
const float kChannelPlain = 0.5;    // the share out to which the floor's smoothness fades up its walls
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
};

ChannelPlace channelPlace(PlanetPoint pp) {
  ChannelPlace o;
  o.n = textureSize(drainage, 0).x;
  float fn = float(o.n);
  vec3 p = pp.hi + pp.lo;
  int f = channelFaceOf(p);
  channelFace(f, o.look, o.up);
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
  vec3 cellX, placeX, cellY, placeY;
  planetLattice(pp, fn * 0.5, vec3(0.0), cellX, placeX);
  planetLattice(pp, fn * 0.5, vec3(31.7, 7.1, 19.3), cellY, placeY);
  vec2 wobble = 2.0 * vec2(smoothNoiseAt(cellX, placeX), smoothNoiseAt(cellY, placeY)) - 1.0;
  vec2 move = -bend * wobble * vec2(sin(TAU * off.y), sin(TAU * off.x));
  // And shorter bends between the centres, so no valley runs straight for long.
  planetLattice(pp, fn * 2.0, vec3(5.3, 83.1, 41.9), cellX, placeX);
  planetLattice(pp, fn * 2.0, vec3(67.7, 13.9, 97.1), cellY, placeY);
  wobble = 2.0 * vec2(smoothNoiseAt(cellX, placeX), smoothNoiseAt(cellY, placeY)) - 1.0;
  move += kChannelWander * smoothstep(0.0, 4.0 / fn, edge) * smoothstep(0.03, 0.25, length(off)) * wobble;
  o.bent = PlanetPoint(pp.hi, pp.lo + (2.0 * ahead / fn) * (o.right * move.x - o.up * move.y));
  o.at = home + ivec2(floor(off + 0.5 + move));
  o.g = vec2(home) + 0.5 + off + move;
  return o;
}

// The cell `ij` from the corner of a place's face (past its edges, on the faces beyond).
ivec3 channelCellAt(ChannelPlace o, ivec2 ij) {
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
const float kLakeRim = 3e-4;  // how far over its level the ground stands (at least) at that share (`h`)

// How far a lake's surroundings are drawn aside at a place (cells): noise at three lengths, so a shore the rim alone
// holds (its ground lying under the lake's level all round) has bays, not the straight edges of the map's cells. None
// at the cells' centres, where the map is exact.
vec2 channelShore(ChannelPlace o, PlanetPoint pp) {
  vec2 by = vec2(0.0);
  float deep = 0.5;
  for (int k = 0; k < 3; ++k) {
    vec3 cellX, placeX, cellY, placeY;
    float per = float(o.n) * kShoresPer[k];
    planetLattice(pp, per, vec3(17.9, 61.3, 29.1), cellX, placeX);
    planetLattice(pp, per, vec3(53.7, 8.3, 83.9), cellY, placeY);
    by += deep * (2.0 * vec2(smoothNoiseAt(cellX, placeX), smoothNoiseAt(cellY, placeY)) - 1.0);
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

// A river's own bends within its valley's floor: noise at six lengths (this many a radian for each cell of a face's
// side: whole powers of two, as `planetLattice` wants; from 20 km to 5 m on an Earth), each bending it where it is
// several times as long as the river is wide, and only fraying its banks where it is shorter.
const int kBends = 6;
const float kBendsPer[6] = float[6](2.0, 8.0, 32.0, 128.0, 1024.0, 8192.0);

struct ChannelBends {
  vec3 by[6];   // how far a place is moved by each (its lengths)
  bool made;
};

void channelBends(ChannelPlace o, PlanetPoint pp, inout ChannelBends bends) {
  if (bends.made) return;
  bends.made = true;
  for (int k = 0; k < kBends; ++k) {
    float per = float(o.n) * kBendsPer[k];
    vec3 cellX, placeX, cellY, placeY;
    planetLattice(pp, per, vec3(11.3, 47.9, 5.7), cellX, placeX);
    planetLattice(pp, per, vec3(73.1, 2.9, 38.3), cellY, placeY);
    vec2 by = 2.0 * vec2(smoothNoiseAt(cellX, placeX), smoothNoiseAt(cellY, placeY)) - 1.0;
    bends.by[k] = o.right * by.x - o.up * by.y;
  }
}

// How far a place is moved for a river of half-width `wide` in a valley of half-width `valley` (radians).
vec3 channelBend(ChannelPlace o, ChannelBends bends, float wide, float valley) {
  vec3 move = vec3(0.0);
  for (int k = 0; k < kBends; ++k) {
    float len = 1.0 / (float(o.n) * kBendsPer[k]);
    float deep = mix(0.14, 0.45, smoothstep(6.0 * wide, 18.0 * wide, len));
    move += bends.by[k] * min(deep * len, 0.1 * valley);
  }
  return move;
}

// The river of the channel `ab` from a cell's centre, its place `aq` from there, `s` of the way along it: `from` and
// `to` the two cells' water (`channelWater`). It narrows to nothing toward a lake's cell, from one alike. `off` how far
// the place lies from the river's middle.
ChannelRiver channelRiver(ChannelPlace o, PlanetPoint pp, inout ChannelBends bends, vec3 ab, vec3 aq, float s,
                          vec4 from, vec4 to, float valley, out float off) {
  vec2 wide = channelWide(from.zw, to.zw, s);
  if (to.x >= 0.0) wide *= 1.0 - smoothstep(0.5, 0.9, s);
  if (from.x >= 0.0) wide *= smoothstep(0.1, 0.5, s);
  off = length(aq - s * ab);
  if (wide.y <= 0.0) return kNoRiver;
  channelBends(o, pp, bends);
  vec3 q = aq + channelBend(o, bends, wide.y, valley);
  float at = clamp(dot(q, ab) / dot(ab, ab), 0.0, 1.0);
  off = length(q - at * ab);
  return ChannelRiver(off - wide.x, wide.x, off - wide.y, wide.y);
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
  for (int dj = -1; dj <= 1; ++dj) {
    for (int di = -1; di <= 1; ++di) {
      ivec3 c = channelCellAt(o, o.at + ivec2(di, dj));
      vec4 cell = channelOf(c, n);
      if (cell.z <= 0.0 || cell.w < 0.0) continue;
      int to = int(cell.w + 0.5);
      ivec3 next = ivec3(to / (n * n), to % n, (to / n) % n);
      vec3 a = channelWhole(c, n);
      vec3 b = channelWhole(next, n);
      vec3 ab = channelFrom(a, planetPoint(b));
      vec3 aq = channelFrom(a, o.bent);
      float s = clamp(dot(aq, ab) / dot(ab, ab), 0.0, 1.0);
      float off = length(aq - s * ab);
      float across = off / cell.z;
      if (across >= 1.0) continue;
      float bent;
      vec4 from = channelWater(c, n), into = channelWater(next, n);
      river = channelMeet(river, channelRiver(o, pp, bends, ab, aq, s, from, into, cell.z, bent));
      float bed = mix(cell.x, cell.y, s);
      // A valley that ends or begins at the lake lays its floor out just over the water, so only its river and what the
      // ground's own relief sinks lie under it; it passes any other lake over its level.
      bool ends = shore > 0.0 && (from.x == lake.level || into.x == lake.level);
      bed = mix(bed, ends ? lake.level + kLakeBank : max(bed, lake.level), shore);
      // A river that ends at its sea lays its floor out as far as the coast; past it the ground lies as it stands.
      float ashore = into.x < -1.5 ? smoothstep(0.5 - kSeaMouth, 0.5, h) : 1.0;
      float reach = 1.0 - smoothstep(kChannelFloor, 1.0, across);
      carved = min(carved, mix(h, bed, reach));
      float weight = (1.0 - across) * (1.0 - across) / (across * across + 1e-6);
      // What it lays down ends as raggedly as the river bends, but at its middle and the valley's edge.
      float laid = across + 2.5 * across * (1.0 - across) * (bent / cell.z - across);
      fill += weight * vec2(ashore * max(bed - h, 0.0) * (1.0 - smoothstep(kChannelFloor, 1.0, laid)), 1.0);
      float bare = (1.0 - under) * (into.x < -1.5 ? 1.0 - smoothstep(0.0, kLakeMouth, 0.5 - h) : 1.0);
      plain = max(plain, bare * (1.0 - smoothstep(kChannelFloor, kChannelPlain, across)));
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

// The river nearest a point alone (as `planetChanneled` finds it).
ChannelRiver planetRiver(PlanetPoint pp) {
  ChannelPlace o = channelPlace(pp);
  int n = o.n;
  ChannelRiver river = kNoRiver;
  ChannelBends bends;
  bends.made = false;
  for (int dj = -1; dj <= 1; ++dj) {
    for (int di = -1; di <= 1; ++di) {
      ivec3 c = channelCellAt(o, o.at + ivec2(di, dj));
      vec4 cell = channelOf(c, n);
      if (cell.z <= 0.0 || cell.w < 0.0) continue;
      int to = int(cell.w + 0.5);
      ivec3 next = ivec3(to / (n * n), to % n, (to / n) % n);
      vec3 a = channelWhole(c, n);
      vec3 ab = channelFrom(a, planetPoint(channelWhole(next, n)));
      vec3 aq = channelFrom(a, o.bent);
      float s = clamp(dot(aq, ab) / dot(ab, ab), 0.0, 1.0);
      float off = length(aq - s * ab);
      if (off >= cell.z) continue;
      river = channelMeet(river, channelRiver(o, pp, bends, ab, aq, s, channelWater(c, n), channelWater(next, n),
                                              cell.z, off));
    }
  }
  return river;
}

// The share of a pixel `foot` wide (radians) that a band of half-width `wide` covers whose edge lies `outside` it:
// a band thinner than a pixel fades instead of flickering.
float channelCover(float outside, float wide, float foot) {
  if (wide <= 0.0) return 0.0;
  float d = outside + wide;
  return saturate((min(wide, d + 0.5 * foot) - max(-wide, d - 0.5 * foot)) / foot);
}
