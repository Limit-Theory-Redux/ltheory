#include common

// A spray of leaves, the picture a tree's leaves are drawn with (include/tree_images): a twig up the middle from the
// lower edge, side twigs off it, leaves along them. Each picture's leaves by their kind: broad ones, small leaflets,
// a conifer's needles, the lower half of a fern's frond. The second four are the first three as whole boughs, and the
// frond's upper half.

layout(location = 0) out vec4 outLook;
layout(location = 1) out vec4 outForm;

#group 2
layout(std140) uniform Params {
  vec4 place;  // x, y: the picture's first texel; z: its side (texels); w: which
};

const int kOver = 4;

float chanceOf(float k, float salt) {
  return fract(sin(k * 12.9898 + salt * 78.233) * 43758.5453);
}

// The leaf that starts at `base`, its axis at the angle `turn` from up, `size` long and `wide` broad at most (halves),
// over the point `p`: x how far along it (0..1), y across (-1..1); outside when z is 0.
vec3 leafAt(vec2 p, vec2 base, float turn, float size, float wide, float blunt) {
  vec2 d = p - base, axis = vec2(sin(turn), cos(turn));
  float u = dot(d, axis) / size, v = dot(d, vec2(axis.y, -axis.x));
  if (u <= 0.0 || u >= 1.0) return vec3(0.0);
  float w = wide * pow(sin(3.14159265 * pow(u, blunt)), 0.85);
  return abs(v) < w ? vec3(u, v / w, 1.0) : vec3(0.0);
}

// Whether `p` lies on a twig from `a` to `b`.
bool onTwig(vec2 p, vec2 a, vec2 b, float thick) {
  vec2 d = b - a;
  float t = clamp(dot(p - a, d) / dot(d, d), 0.0, 1.0);
  return length(p - a - d * t) < thick * (1.0 - 0.6 * t);
}

// The needles of a shoot `size` long at the place `along` and `across` it, drawn over `look` and `tilt`: two rows a
// side, one in the picture's plane, over it a shorter one that points at the eye, closing to a tuft at the shoot's tip.
// Its wood shows between them. `tone` the shoot's own, `thick` a needle's half width.
void needlesAt(float along, float across, float size, float seed, float tone, float thick, inout vec4 look,
               inout vec3 tilt) {
  if (along < -0.01 || along > size + 0.03 || abs(across) > 0.036) return;
  float off = abs(across), hand = across >= 0.0 ? 1.0 : -1.0;
  float wood = 0.0028 * (1.0 - 0.5 * clamp(along / size, 0.0, 1.0));
  if (off < wood && along >= 0.0 && along <= size) look = vec4(0.42, 0.0, 1.0, 1.0);
  for (int row = 0; row < 2; ++row) {
    float lean = row == 0 ? 0.95 : 0.6, gap = row == 0 ? 0.0088 : 0.0105, most = row == 0 ? 0.028 : 0.018;
    float first = floor((along - off / tan(lean)) / gap) - 1.0;
    for (int k = 0; k < 4; ++k) {
      float n = first + float(k), id = n + (hand > 0.0 ? 0.0 : 311.0) + 97.0 * float(row) + 61.0 * seed;
      float s = (n + 0.7 * (chanceOf(id, 2.0) - 0.5)) * gap;
      if (s < 0.0 || s > size) continue;
      float a = (lean + 0.45 * (chanceOf(id, 3.0) - 0.5)) * (1.0 - 0.65 * smoothstep(size - 0.03, size, s));
      float len = most * (0.72 + 0.5 * chanceOf(id, 4.0)) * (1.0 - 0.25 * s / size);
      vec2 d = vec2(along - s, off);
      float u = (d.x * cos(a) + d.y * sin(a)) / len, v = abs(d.x * sin(a) - d.y * cos(a));
      if (u < 0.0 || u > 1.0 || v > thick * (1.0 - 0.55 * u * u)) continue;
      // Each faces its own way and has its own shade, palest at its tip; those beneath, and all at the twig, lie in
      // the others' shade.
      float shown = (row == 0 ? 0.55 : 0.8) + 0.2 * u;
      look = vec4((0.08 + 0.55 * chanceOf(id, 5.0) + 0.25 * u) * (row == 0 ? 0.8 : 1.15) * tone, 1.0, shown, 1.0);
      tilt = vec3(0.3 * hand + 1.5 * (chanceOf(id, 6.0) - 0.5), 0.25 + 1.2 * (chanceOf(id, 7.0) - 0.5), 0.9);
    }
  }
}

// A conifer's spray at `p`: shoots off its stem to both sides, side shoots off those, needles round them all.
void needleSpray(vec2 p, float thick, out vec4 look, out vec3 tilt) {
  look = vec4(0.0);
  tilt = vec3(0.0, 0.0, 1.0);
  if (onTwig(p, vec2(0.0), vec2(0.0, 0.74), 0.006)) look = vec4(0.45, 0.0, 1.0, 1.0);
  const int kShoots = 19;
  for (int t = 0; t < kShoots; ++t) {
    float ft = float(t), f = ft / float(kShoots - 1);
    float side = t == kShoots - 1 ? 0.0 : (t % 2 == 0 ? 1.0 : -1.0);
    float turn = side * (1.05 - 0.4 * f) * (0.88 + 0.24 * chanceOf(ft, 1.0)) + 0.25 * (chanceOf(ft, 9.0) - 0.5);
    float size = 0.5 * (1.0 - 0.55 * f) * (0.78 + 0.4 * chanceOf(ft, 8.0));
    if (side == 0.0) { turn = 0.0; size = 0.2; }
    vec2 d = p - vec2(0.0, 0.04 + 0.7 * pow(f, 0.9));
    // Past the reach of the shoot and those off it.
    if (length(d) > 1.25 * size + 0.04) continue;
    vec2 axis = vec2(sin(turn), cos(turn));
    // It bends on toward the spray's tip.
    float along = dot(d, axis), across = dot(d, vec2(axis.y, -axis.x)) + 0.3 * side * along * along;
    needlesAt(along, across, size, ft, 0.8 + 0.4 * chanceOf(ft, 4.0), thick, look, tilt);
    for (int m = 0; m < 3; ++m) {
      float id = ft * 3.0 + float(m), own = size * (0.42 - 0.1 * float(m)) * (0.7 + 0.6 * chanceOf(id, 14.0));
      if (own < 0.05) continue;
      float at = size * (0.3 + 0.2 * float(m) + 0.08 * chanceOf(id, 15.0));
      vec2 from = axis * at - vec2(axis.y, -axis.x) * (0.3 * side * at * at), e = d - from;
      if (length(e) > own + 0.04) continue;
      float way = turn - 0.6 * side * at
                + ((m + t) % 2 == 0 ? -1.0 : 1.0) * (0.75 + 0.2 * chanceOf(id, 16.0));
      vec2 q = vec2(sin(way), cos(way));
      needlesAt(dot(e, q), dot(e, vec2(q.y, -q.x)), own, 19.0 + id, 0.8 + 0.4 * chanceOf(id, 17.0), thick, look,
                tilt);
    }
  }
  // The stem's own needles.
  if (abs(p.x) > 0.004) needlesAt(p.y - 0.02, p.x, 0.73, 80.0, 1.0, thick, look, tilt);
}

// What the spray shows at `p` (x -0.5..0.5, y 0..1): its tone, whether leaf, 0, 1 where there is any; its tilt.
void sprayAt(vec2 p, int kind, out vec4 look, out vec3 tilt) {
  look = vec4(0.0);
  tilt = vec3(0.0, 0.0, 1.0);
  bool frond = kind == 3;
  if (onTwig(p, vec2(0.0), vec2(0.0, 0.92), frond ? 0.008 : 0.011)) look = vec4(0.5, frond ? 1.0 : 0.0, 1.0, 1.0);
  int twigs = kind == 3 ? 1 : (kind == 0 ? 9 : 13);
  for (int t = 0; t < twigs; ++t) {
    float ft = float(t), last = float(twigs - 1);
    float aside = t == twigs - 1 ? 0.0 : (t % 2 == 0 ? 1.0 : -1.0);
    float at = kind == 3 ? 0.0 : (0.06 + 0.72 * ft / max(last, 1.0));
    float turn = aside * (0.95 - 0.35 * ft / max(last, 1.0)) * (0.9 + 0.2 * chanceOf(ft, 1.0));
    float size = kind == 3 ? 1.0 : 0.42 * (1.0 - 0.45 * ft / max(last, 1.0));
    if (kind != 3) size *= 0.75 + 0.45 * chanceOf(ft, 8.0);
    if (aside == 0.0 && kind != 3) size = 0.24;
    vec2 base = vec2(0.0, at), axis = vec2(sin(turn), cos(turn));
    // Past the reach of this twig's leaves.
    vec2 d = p - base;
    float along = dot(d, axis), off = abs(dot(d, vec2(axis.y, -axis.x)));
    if (kind != 3 && (along < -0.12 || along > size + 0.12 || off > 0.12)) continue;
    if (kind != 3 && onTwig(p, base, base + axis * size, 0.007)) look = vec4(0.5, 0.0, 1.0, 1.0);
    int leaves = kind == 3 ? 44 : (kind == 0 ? 11 : 24);
    for (int l = 0; l < leaves; ++l) {
      float fl = float(l), id = ft * 43.0 + fl;
      float s = (fl + 0.5) / float(leaves);
      float hand = l == leaves - 1 ? 0.0 : (l % 2 == 0 ? 1.0 : -1.0);
      vec2 from = base + axis * (size * (0.12 + 0.88 * s));
      float len, wide, open, blunt;
      if (kind == 0) {
        len = 0.082 * (0.65 + 0.7 * chanceOf(id, 2.0));
        wide = 0.27 * len;
        open = hand * (0.95 + 1.5 * (chanceOf(id, 3.0) - 0.5));
        blunt = 0.8;
      } else if (kind == 1) {
        len = 0.046 * (0.8 + 0.4 * chanceOf(id, 2.0));
        wide = 0.24 * len;
        open = hand * (1.15 + 0.3 * (chanceOf(id, 3.0) - 0.5));
        blunt = 0.9;
      } else {
        // A frond's blades, longest a third of the way up.
        len = 0.225 * pow(sin(3.14159265 * pow(0.04 + 0.95 * s, 0.6)), 0.8) + 0.015;
        wide = 0.015;
        open = hand * (1.35 - 0.5 * s);
        blunt = 0.55;
      }
      vec3 leaf = leafAt(p, from, turn + open, len, wide, blunt);
      if (leaf.z < 0.5) continue;
      // A frond's blades are cut to small teeth.
      if (kind == 3 && abs(leaf.y) > 0.55 + 0.45 * abs(fract(leaf.x * 13.0) - 0.5) * 2.0) continue;
      float rib = 1.0 - smoothstep(0.03, 0.12, abs(leaf.y));
      float vein = 0.5 + 0.5 * sin((leaf.x - 0.35 * abs(leaf.y)) * 34.0);
      look = vec4(0.32 + 0.36 * chanceOf(id, 5.0) + 0.1 * rib + (kind == 0 ? 0.06 * vein : 0.0), 1.0, 1.0, 1.0);
      // Folded along its rib, its tip hanging, turned at chance.
      vec2 turned = 0.8 * (vec2(chanceOf(id, 6.0), chanceOf(id, 7.0)) - 0.5);
      tilt = vec3(0.35 * leaf.y + turned.x, 0.35 * (leaf.x - 0.4) + turned.y, 1.0);
    }
  }
}

// A bough of leaves as they lie seen from outside: at chance over a round patch with gaps, tips outward, the later over
// the earlier.
void leavesAt(vec2 p, int kind, out vec4 look, out vec3 tilt) {
  look = vec4(0.0);
  tilt = vec3(0.0, 0.0, 1.0);
  for (int t = 0; t < 5; ++t) {
    float turn = 0.42 * (float(t) - 2.0);
    if (onTwig(p, vec2(0.0), 0.8 * vec2(sin(turn), cos(turn)), 0.008)) look = vec4(0.5, 0.0, 1.0, 1.0);
  }
  int leaves = kind == 0 ? 190 : 320;
  for (int l = 0; l < leaves; ++l) {
    float id = float(l);
    float a = 6.2831853 * chanceOf(id, 21.0), r = 0.42 * sqrt(chanceOf(id, 22.0));
    vec2 base = vec2(0.0, 0.5) + r * vec2(cos(a), sin(a)), d = p - base;
    float len = (kind == 0 ? 0.088 : 0.056) * (0.65 + 0.7 * chanceOf(id, 23.0));
    if (dot(d, d) > len * len) continue;
    if (sin(14.0 * base.x + 1.3) * sin(12.0 * base.y + 0.4) + 0.5 * sin(23.0 * base.x + 19.0 * base.y) > 0.5) continue;
    float turn = atan(base.x, base.y - 0.02) + 2.4 * (chanceOf(id, 24.0) - 0.5);
    vec3 leaf = leafAt(p, base, turn, len, (kind == 0 ? 0.29 : 0.25) * len, 0.8);
    if (leaf.z < 0.5) continue;
    float deep = 0.65 + 0.35 * id / float(leaves);
    look = vec4((0.26 + 0.44 * chanceOf(id, 25.0)) * deep, 1.0, deep, 1.0);
    tilt = vec3(1.3 * (chanceOf(id, 26.0) - 0.5) + base.x, 1.3 * (chanceOf(id, 27.0) - 0.5) + base.y - 0.5, 1.0);
  }
}

// A conifer's bough: sprays off one stem, smaller toward its tip, the later over the earlier.
void boughAt(vec2 p, out vec4 look, out vec3 tilt) {
  look = vec4(0.0);
  tilt = vec3(0.0, 0.0, 1.0);
  if (onTwig(p, vec2(0.0), vec2(0.03, 0.8), 0.009)) look = vec4(0.5, 0.0, 1.0, 1.0);
  for (int k = 0; k < 10; ++k) {
    float fk = float(k), hand = k == 9 ? 0.0 : (k % 2 == 0 ? 1.0 : -1.0);
    float turn = hand * (1.25 - 0.085 * fk) + 0.5 * (chanceOf(fk, 11.0) - 0.5);
    float size = (0.47 - 0.012 * fk) * (0.8 + 0.4 * chanceOf(fk, 12.0));
    vec2 d = p - vec2(0.0, 0.02 + 0.062 * fk), axis = vec2(sin(turn), cos(turn));
    vec2 q = vec2(dot(d, vec2(axis.y, -axis.x)), dot(d, axis)) / size;
    if (abs(q.x) > 0.5 || q.y < 0.0 || q.y > 1.0) continue;
    vec4 own;
    vec3 leans;
    needleSpray(q, 0.0033, own, leans);
    if (own.w <= 0.0) continue;
    look = vec4(own.x * (0.75 + 0.5 * chanceOf(fk, 13.0)), own.yzw);
    // Its leaves lean by the spray's own way out.
    tilt = vec3(axis.y * leans.x + axis.x * leans.y, axis.y * leans.y - axis.x * leans.x, leans.z)
         + 0.5 * vec3(axis.x, axis.y - 0.6, 0.0);
  }
}

void main() {
  vec4 look = vec4(0.0);
  vec3 form = vec3(0.0);
  for (int j = 0; j < kOver; ++j) {
    for (int i = 0; i < kOver; ++i) {
      vec2 p = (gl_FragCoord.xy - 0.5 - place.xy + (vec2(ivec2(i, j)) + 0.5) / float(kOver)) / place.z;
      vec4 s;
      vec3 tilt;
      int which = int(place.w + 0.5);
      if (which == 4 || which == 5) leavesAt(vec2(p.x - 0.5, p.y), which % 4, s, tilt);
      else if (which % 4 == 3) sprayAt(0.5 * vec2(p.x - 0.5, p.y + (which == 7 ? 1.0 : 0.0)), 3, s, tilt);
      else if (which == 2) needleSpray(vec2(p.x - 0.5, p.y), 0.0019, s, tilt);
      else if (which != 6) sprayAt(vec2(p.x - 0.5, p.y), which % 4, s, tilt);
      else boughAt(vec2(p.x - 0.5, p.y), s, tilt);
      look += vec4(s.xyz * s.w, s.w);
      form += (0.5 + 0.5 * normalize(tilt)) * s.w;
    }
  }
  outLook = look / float(kOver * kOver);
  outForm = vec4(form / float(kOver * kOver), 0.5 * look.w / float(kOver * kOver));
}
