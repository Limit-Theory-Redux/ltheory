// A terrain world's river valleys (PlanetDrainage, PlanetChannelMap), carved into its ground by every reader of
// its height (the far body's bake, the terrain's patches, the readback) alike. The includer declares
// `uniform sampler2D drainage;`: one texel a drainage cell, the faces' n x n cells stacked (face 0's rows first),
// each texel x its channel's bed (`h`) at its centre, y the bed where it ends, z its valley's half-width (radians;
// 0 for none) and w the cell its channel runs to (-1 for none).
//
// A point looks for channels in the cells round it, a channel the segment from its cell's centre to the next's
// (Génevaux et al. 2013's river primitives, a skeleton with a profile across it). Across a valley's half-width the
// ground is replaced by its profile: a floor at the bed (filling a hollow, as sediment would) and walls rising to
// the ground as it stands, never above it, so the valley ends where its walls meet the ground, with no seam. Its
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

// The ground `h` at the direction `pp` (unit) with its valleys carved; `carve` 0 leaves it as it stands.
float planetChanneled(float h, PlanetPoint pp, float carve, out float plain) {
  plain = 0.0;
  if (carve <= 0.0) return h;
  int n = textureSize(drainage, 0).x;
  float fn = float(n);
  vec3 p = pp.hi + pp.lo;
  int f = channelFaceOf(p);
  vec3 look, up;
  channelFace(f, look, up);
  vec3 right = cross(up, look);
  float ahead = dot(p, look);
  vec2 xy = vec2(dot(p, right), -dot(p, up)) / ahead;
  // Its cell, and its place from the cell's centre (in cells).
  ivec2 home = clamp(ivec2(floor((xy + 1.0) * 0.5 * fn)), ivec2(0), ivec2(n - 1));
  vec3 k = vec3(vec2(2 * home + 1 - n), 0.0);
  vec3 big = vec3(fn * vec2(dot(pp.hi, right), -dot(pp.hi, up)) - k.xy * dot(pp.hi, look), 0.0);
  vec2 rest = fn * vec2(dot(pp.lo, right), -dot(pp.lo, up)) - k.xy * dot(pp.lo, look);
  vec2 off = (channelExact(big).xy + rest) / (2.0 * ahead);
  // The bend: along each axis by noise, times a sine nought at the cells' centres and edges.
  float edge = 1.0 - max(abs(xy.x), abs(xy.y));
  float bend = kChannelMeander * smoothstep(0.0, 4.0 / fn, edge);
  vec3 cellX, placeX, cellY, placeY;
  planetLattice(pp, fn * 0.5, vec3(0.0), cellX, placeX);
  planetLattice(pp, fn * 0.5, vec3(31.7, 7.1, 19.3), cellY, placeY);
  vec2 wobble = 2.0 * vec2(smoothNoiseAt(cellX, placeX), smoothNoiseAt(cellY, placeY)) - 1.0;
  vec2 move = -bend * wobble * vec2(sin(TAU * off.y), sin(TAU * off.x));
  PlanetPoint q = PlanetPoint(pp.hi, pp.lo + (2.0 * ahead / fn) * (right * move.x - up * move.y));
  ivec2 at = home + ivec2(floor(off + 0.5 + move));
  float carved = h;
  bool near = false;
  for (int dj = -1; dj <= 1; ++dj) {
    for (int di = -1; di <= 1; ++di) {
      ivec3 c = channelCell(channelDir(look, up, right, vec2(at + ivec2(di, dj)) + 0.5, fn), n);
      vec4 cell = texelFetch(drainage, ivec2(c.y, c.x * n + c.z), 0);
      if (cell.z <= 0.0 || cell.w < 0.0) continue;
      int to = int(cell.w + 0.5);
      vec3 a = channelWhole(c, n);
      vec3 b = channelWhole(ivec3(to / (n * n), to % n, (to / n) % n), n);
      vec3 ab = channelFrom(a, planetPoint(b));
      vec3 aq = channelFrom(a, q);
      float s = clamp(dot(aq, ab) / dot(ab, ab), 0.0, 1.0);
      float across = length(aq - s * ab) / cell.z;
      if (across >= 1.0) continue;
      float bed = mix(cell.x, cell.y, s);
      float walls = min(h, mix(bed, h, smoothstep(kChannelFloor, 1.0, across)));
      float v = mix(walls, bed, 1.0 - smoothstep(0.5 * kChannelFloor, kChannelFloor, across));
      carved = near ? min(carved, v) : v;
      plain = max(plain, 1.0 - smoothstep(kChannelFloor, kChannelPlain, across));
      near = true;
    }
  }
  return carved;
}
