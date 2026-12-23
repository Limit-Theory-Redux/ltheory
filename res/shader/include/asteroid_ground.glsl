#ifndef include_asteroid_ground
#define include_asteroid_ground

/* -- The ground of a small body ----------------------------------------------------
   Relief finer than an asteroid's mesh, as shading: craters, broken rock faces,
   stones and grit over the rock's own coordinates (object units, its radius 1).
   Most layers are a lattice of cells `cell` wide with one thing in each, and
   only the eight cells round a point are looked at: a centre lies at most
   AS_JITTER off its cell's middle and nothing reaches farther than AS_REACH of
   a cell. A layer fades out before its things shrink to a few pixels (asSeen),
   so nothing shimmers, and one that is not seen costs nothing.

   A layer changes AsGround: the normal the light meets (object space), what the
   surface there is, and how much light its hollows keep out.
------------------------------------------------------------------------------------ */

#define AS_JITTER 0.7   // of a cell, the full span
#define AS_REACH  0.62

struct AsGround {
  vec3 n;        // the normal
  vec3 stand;    // the normal of what stones stand on: the rock's own, or the stone they lie on
  float stone;   // on a stone (0..1), its shade below
  float shade;   // the brightness of the stone or the rock face here, about 1
  float id;      // the stone's own number (0..1), the same all over it
  float gap;     // light the gaps and the foot of stones keep (0..1)
  float fresh;   // rock laid open by a young crater (0..1)
  float floor_;  // on a crater's floor, where dust settles (0..1)
  float squeeze; // how many times narrower than the ground the picture of the stone's face here is (1 the same)
  vec3 shift;    // how far the block of rock here has slipped along its cracks (object units)
};

// Three even numbers (0..1) for a cell (whole numbers up to a few thousand), other ones for each salt.
vec3 asHash(vec3 c, uint salt) {
  c += floor(fract(float(salt & 4095u) * vec3(0.7548777, 0.5698403, 0.3247180)) * 1024.0);
  vec3 q = fract(c * vec3(0.1031, 0.1030, 0.0973));
  q += dot(q, q.yxz + 33.33);
  return fract((q.xxy + q.yxx) * q.zyx);
}

// Three more of a cell, from its first.
vec3 asMore(vec3 h) {
  return fract((h.zxy * 57.31 + 3.1) * (h.yzx * 23.7 + 1.7));
}

// Smooth noise at p, a feature about 1 across: x its value (about -1..1), yzw its gradient. Read from the
// tiling volume `texNoise` (the including shader's, GroundNoise: 16 cells a side), which lies askew, so that
// no flat face shows it repeat.
vec4 asNoise(vec3 p, uint salt) {
  const mat3 askew = mat3(vec3(0.36, 0.48, -0.8), vec3(-0.8, 0.6, 0.0), vec3(0.48, 0.64, 0.6));
  vec3 q = askew * p + float(salt & 1023u) * vec3(3.7548777, 5.5698403, 7.3247180);
  vec4 v = textureLod(texNoise, fract(q / 16.0), 0.0);
  return vec4(v.x, v.yzw * askew);
}

// How much of a layer of `cell` wide cells shows at a pixel `px` wide: all while a cell spans 16
// pixels (its things about 6), none below 6.
float asSeen(float cell, float px) {
  return smoothstep(6.0, 16.0, cell / px);
}

// The eight cells' corner nearest below q, and corner k (0..7) of the cube over it.
vec3 asCorner(int k) {
  return vec3(float(k & 1), float((k >> 1) & 1), float((k >> 2) & 1));
}

// A cheap bend of a layer's space, about 1 across, that breaks the straight lines of what lies in it.
vec3 asBend(vec3 q, float freq) {
  vec3 w = q * freq * vec3(1.0, 1.13, 0.91);
  vec3 v = sin(w.yzx + 1.9 * sin(1.7 * w.zxy));
  return 0.7 * v + 0.3 * sin(3.3 * w.zxy + 2.1 * v.yzx);
}

// The part of v along the surface whose normal is n.
vec3 asAlong(vec3 v, vec3 n) {
  return v - n * dot(v, n);
}

/* One size of craters: a bowl as deep as `depth` radii with a crest and a blanket thrown
   out round it, old ones worn down and floored with dust. `share` of the cells hold one. */
void asCraters(inout AsGround g, vec3 p, vec3 n, float cell, float share, float depth, float seen, uint salt) {
  vec3 q = p / cell;
  vec3 base = floor(q - 0.5);
  float wob = 0.11 * asBend(q, 11.0).x;
  vec3 slope = vec3(0.0);
  for (int k = 0; k < 8; ++k) {
    vec3 c = base + asCorner(k);
    vec3 h = asHash(c, salt);
    vec3 m = asMore(h);
    if (m.x > share) continue;
    vec3 rel = q - (c + 0.5 + AS_JITTER * (h - 0.5));
    float off = dot(rel, n);
    float there = 1.0 - smoothstep(0.12, 0.32, abs(off));  // its middle lies on the surface, about
    if (there <= 0.0) continue;
    vec3 flat_ = rel - n * off;
    float r = mix(0.1, AS_REACH / 1.75, m.y * m.y);
    float d = length(flat_);
    float t = d / r * (1.0 + wob);
    if (t > 1.75) continue;
    float young = m.z * m.z;           // 1 sharp and bare, 0 worn down
    float k1 = there * mix(0.3, 1.0, young);
    vec3 dir = flat_ / max(d, 1e-5);
    float in_ = 1.0 - smoothstep(0.94, 1.03, t);
    float wall = 2.0 * depth * t * smoothstep(0.12, 0.5, t);
    float apron = -0.42 * exp(-3.4 * max(t - 1.0, 0.0)) * (1.0 - smoothstep(1.3, 1.75, t));
    // The bowl was dug through what lay there before it
    slope = mix(slope, vec3(0.0), in_ * there);
    slope += dir * (k1 * mix(apron, wall, in_));
    g.floor_ = max(g.floor_ * (1.0 - in_ * there), there * (1.0 - smoothstep(0.25, 0.75, t)));
    g.fresh = max(g.fresh * (1.0 - 0.7 * in_ * there), there * smoothstep(0.55, 0.95, young)
                  * smoothstep(0.35, 0.8, t) * (1.0 - smoothstep(1.0, 1.7, t)));
  }
  g.n = normalize(g.n - seen * slope);
}

/* Long cracks across bare rock: the lines where a smooth noise passes zero, about as wide
   everywhere, open here and closed there. `share` (0..1) is how bare the rock lies. */
void asCracks(inout AsGround g, vec3 p, float cell, float share, float seen, uint salt) {
  vec3 q = p / cell;
  vec4 w = asNoise(q, salt);
  if (abs(w.x) > 0.5) return;                // far from any line
  vec4 o = asNoise(q * 2.7, salt + 5u);
  float v = w.x + 0.22 * o.x + 0.02 * asBend(q, 9.0).x;
  vec3 slope = asAlong(w.yzw + 0.6 * o.yzw, g.n);
  float steep = length(slope);
  float off = v / max(steep, 0.35);          // the distance to the line, of a cell
  float open = share * seen * smoothstep(0.1, 0.4, o.x + 0.1);
  float crack = exp(-off * off * 5000.0) * open;
  g.gap *= 1.0 - 0.6 * crack;
  g.n = normalize(g.n + slope / max(steep, 1e-3) * (24.0 * off * exp(-off * off * 3000.0) * open));
}

// What the line up from the surface leaves a layer's stones by, so far.
struct AsTop {
  float at;      // how high (of a cell)
  vec3 face;     // the face there
  float shade;   // the stone's brightness
  vec3 slip;     // its number (-0.5..0.5 each)
};

/* A stone: a box with two corners cut off, on its widest side and a little tilted, where the line up from
   the surface toward the eye (n + lean, lean along the surface) leaves it. h its cell's hash, flat_ the way
   from its middle along the surface, r its size and deep how far its middle lies under the surface. */
void asStone(inout AsTop top, vec3 n, vec3 lean, vec3 h, vec3 flat_, float r, float deep, mat3 joints, float joined) {
  vec3 m = asMore(h);
  // Its own axes
  vec3 e = fract(h * 37.7 + m.yzx * 19.3) * 2.0 - 1.0;
  vec3 cc = normalize(mix(n + 0.75 * e, joints[2] + 0.25 * e, joined) + vec3(0.0, 1e-3, 2e-3));
  vec3 a = normalize(cross(cc, mix(e.yzx + vec3(2e-3, 0.0, 1e-3), joints[0], joined)) + vec3(1e-4));
  vec3 b = cross(cc, a);
  vec3 o = flat_ + n * deep;
  vec3 lo = vec3(dot(a, o), dot(b, o), dot(cc, o));
  vec3 line = n + lean;
  vec3 ld = vec3(dot(a, line), dot(b, line), dot(cc, line));
  vec3 s = vec3(ld.x < 0.0 ? -1.0 : 1.0, ld.y < 0.0 ? -1.0 : 1.0, ld.z < 0.0 ? -1.0 : 1.0);
  vec3 ad = max(abs(ld), vec3(0.02));
  vec3 size = r * vec3(1.0, mix(0.68, 1.0, m.z), mix(0.5, 0.95, h.y));
  // Where the line enters and leaves the box
  vec3 mid = -lo * s / ad;
  vec3 half_ = size / ad;
  vec3 out3 = mid + half_;
  vec3 in3 = mid - half_;
  // Two corners cut off
  vec3 k1 = s * vec3(0.62, 0.55, 0.56);
  vec3 k2 = s * vec3(0.75, -0.5, 0.43);
  float d1 = max(dot(k1, ld), 0.02);
  float d2 = dot(k2, ld);
  float reach1 = dot(size, vec3(0.62, 0.55, 0.56)) * 0.64;
  float reach2 = dot(size, vec3(0.75, 0.5, 0.43)) * 0.66;
  float o1 = (reach1 - dot(k1, lo)) / d1;
  float o2 = d2 > 0.02 ? (reach2 - dot(k2, lo)) / d2 : 1e3;
  float leave = min(min(out3.x, min(out3.y, out3.z)), min(o1, o2));
  float enter = max(in3.x, max(in3.y, in3.z));
  if (leave <= enter || leave <= top.at) return;
  top.at = leave;
  // The faces by how near they are to being the one the line leaves by: the edges are barely worn, as a
  // wide round one would smear the smaller stones that lie on it
  const float wear = 80.0;
  vec3 w = exp(-wear * (out3 - leave));
  float w1 = exp(-wear * (o1 - leave)), w2 = exp(-wear * (o2 - leave));
  vec3 fl = w * s + w1 * k1 + w2 * k2;
  top.face = normalize(a * fl.x + b * fl.y + cc * fl.z);
  top.slip = h - 0.5;
  // Most stones a little darker than the ground, some brighter, a few of another rock altogether
  float t = m.z;
  top.shade = t < 0.6 ? mix(0.7, 0.95, h.z) : (t < 0.96 ? mix(1.1, 1.5, h.z) : 2.1);
}

/* One size of stones, lying on the surface half sunk. `joined` (0..1) makes them blocks of the rock
   itself instead: sunk to their tops, wide, turned the way it breaks (`joints`). `level` is how high the
   dust lies round them (of a cell): stones it reaches over are buried. `many` (0..1): more of them are
   large for their cell. `tone` is how much they differ in brightness. They stand up: a pixel shows what
   its line of sight (`view`, toward the eye) meets first, so a stone hides the ground behind it, and p moves
   onto it (not onto a block, which is the ground itself). Of the stones round a point only the two nearest that
   line for their size are worked out. They stand on the rock's own slope or the stone under them: that of a
   crack or a small crater swings within a stone's height, which would smear the stone. The eye is `away` off
   (as p): one that would stand as tall is sunk to about half that, or the eye would be within it. */
void asStones(inout AsGround g, inout vec3 p, vec3 view, float away, float cell, float level, float many, float tone,
              mat3 joints, float joined, float px, float seen, uint salt) {
  vec3 n = g.stand;
  // On ground seen almost along it, stones can lean no farther and would lie there drawn out flat: they sink
  // into it instead, and blocks fade
  float low = 1.0 - smoothstep(0.06, mix(0.22, 0.3, joined), dot(view, n));
  if (low >= 1.0) return;
  if (joined > 0.0) seen *= 1.0 - low;
  else level += 0.45 * low;
  vec3 q = p / cell;
  q += mix(0.022, 0.018, joined) * asBend(q, 7.0);  // chipped edges
  // How far the line of sight leans over from the normal, per height: at most so far that the stones it
  // passes are among the eight cells. A block is looked at from straight above, wherever the eye is
  vec3 lean = asAlong(view, n) / max(dot(view, n), 0.2);
  lean *= joined > 0.0 ? 0.0 : min(1.0, 0.9 / max(length(lean), 1e-3));
  vec3 base = floor(q + 0.12 * lean - 0.5);
  float foot = 0.0;     // the shade at the foot of the stones round it
  // The nearest stone and the next: how near, hash, way from its middle, size and depth
  float near1 = 1e3, near2 = 1e3;
  vec3 h1 = vec3(0.0), h2 = vec3(0.0), f1 = vec3(0.0), f2 = vec3(0.0);
  vec2 s1 = vec2(0.0), s2 = vec2(0.0);
  float size_ = mix(2.6, 0.7, many);
  float most = 0.5 * away / cell;
  for (int k = 0; k < 8; ++k) {
    vec3 c = base + asCorner(k);
    vec3 h = asHash(c, salt);
    vec3 rel = q - (c + 0.5 + AS_JITTER * (h - 0.5));
    float off = dot(rel, n);
    // A stone whose middle is off the surface lies deeper, and past a third of a cell not at all
    float sunk = off * off * 9.0;
    if (sunk > 1.0) continue;
    vec3 flat_ = rel - n * off;
    vec3 m = asMore(h);
    float r = mix(0.14, 0.42, pow(m.x, size_));
    // Its top over the surface, and its middle's place under it
    float deep = r * (mix(-0.25, 0.4, m.y) + 1.1 * sunk + 0.3 * joined);
    float tall = r - deep;
    if (tall > 0.0 && joined <= 0.0) deep += tall - most * (1.0 - exp(-tall / most));
    float over = (r - deep - level) / r;
    if (over <= 0.0) continue;
    float d = length(flat_ + (0.45 * r * over) * lean) / r;
    if (d > 1.6) continue;
    foot = max(foot, saturate(1.5 * over - 0.45) * (1.0 - smoothstep(0.75, 1.55, length(flat_) / r)));
    float near = d - 0.5 * over;
    if (near < near1) {
      near2 = near1; h2 = h1; f2 = f1; s2 = s1;
      near1 = near; h1 = h; f1 = flat_; s1 = vec2(r, deep);
    } else if (near < near2) {
      near2 = near; h2 = h; f2 = flat_; s2 = vec2(r, deep);
    }
  }
  if (near1 > 1e2) return;
  AsTop top = AsTop(level, n, 1.0, vec3(0.0));
  asStone(top, n, lean, h1, f1, s1.x, s1.y, joints, joined);
  if (near2 < 1e2) asStone(top, n, lean, h2, f2, s2.x, s2.y, joints, joined);
  float on = smoothstep(0.0, 0.03 + px / cell, top.at - level) * seen;
  g.gap *= 1.0 - seen * 0.6 * foot * (1.0 - on);
  if (on > 0.0) {
    // No face steeper than the light can still graze, and none far off the ground's where that is seen at a
    // slant: a stone's side is a thin line there, and would be a black one
    float up = dot(top.face, n);
    float least = mix(0.8, 0.25, smoothstep(0.2, 0.65, dot(view, n)));
    vec3 face = normalize(top.face + n * max(least - up, 0.0));
    g.n = normalize(mix(g.n, face, on));
    g.stone = mix(g.stone, 1.0 - joined, on);
    g.shift = mix(g.shift, top.slip * joined * 0.2 * cell, on);
    g.shade = mix(g.shade, mix(1.0, top.shade, tone), on);
    if (on > 0.5 && joined < 0.5) g.id = top.slip.x + 0.5;
    g.gap = mix(g.gap, 1.0, 0.6 * on);
    if (joined > 0.0) return;  // a block is the ground itself: nothing stands up from it
    g.stand = normalize(mix(n, face, on));
    // A step along the ground is this much of a step on the face as it stands, not as it is lit
    vec3 line = n + lean;
    float along = length(line) * length(asAlong(top.face, n)) / max(dot(top.face, line), 0.02);
    g.squeeze *= 1.0 + on * along;
    p += (cell * on * max(top.at, 0.0)) * line;
  }
}

/* The surface's normal N (world) tilted as the object-space normal `d` is off `n`, from how the object
   point p and the world point pos change across the pixel: no matrix, whatever turned and scaled it. */
vec3 asToWorld(vec3 N, vec3 n, vec3 d, vec3 px, vec3 py, vec3 wx, vec3 wy) {
  float k = max(length(wx), length(wy));
  if (k <= 0.0) return N;
  float scale_ = length(wx) / max(length(px), 1e-12);
  // The height's slope along the surface
  float up = max(dot(d, n), 0.2);
  vec3 s = -(d - n * dot(d, n)) / up;
  float dhdx = dot(s, px) * scale_ / k;
  float dhdy = dot(s, py) * scale_ / k;
  wx /= k;
  wy /= k;
  vec3 r1 = cross(wy, N);
  vec3 r2 = cross(N, wx);
  float det = dot(wx, r1);
  if (abs(det) < 1e-5) return N;
  return normalize(abs(det) * N - sign(det) * (dhdx * r1 + dhdy * r2));
}

#endif
