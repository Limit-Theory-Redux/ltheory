#ifndef include_asteroid_surface
#define include_asteroid_surface

#include color
#include math
#include asteroid_ground

/* -- Procedural asteroid surface -------------------------------------------------
   What a procedural asteroid's surface is at an object-space point: its normal,
   colour, roughness and material. AsteroidProcMesh.writeSurface writes the
   parameter vectors per variant (Config.gen.asteroids.compositions and
   `grounds`):
     surfA  x how fine the ground is (0..1, the Asteroid Detail setting), y seed, z regolith amount, w bare metal
     surfB  rgb rock tint, w albedo
     surfC  rgb regolith tint, w ice amount
     surfD  x boulders, y craters, z blocks (0 loose rubble .. 1 jointed rock), w metres per game unit
     surfE  x how much stones differ in brightness, y streaks down steep ground, z how bright fresh
            rock is, w craters' depth (radii)

   Regolith lies on gentle ground, in hollows and on crater floors; steep ground
   is bare rock, broken into blocks along its joints; stones of every size lie on
   both, fewer where the dust is deep, more of them the smaller they are (a power
   law). Craters and blocks are sized by the rock, stones by the metre, and
   detail goes as fine as the pixels show: each layer fades out as it shrinks
   to a few of them, so a far rock pays for its broad colour and little else.
   `ao` is the mesh's baked occlusion (1 open, 0 deep).
----------------------------------------------------------------------------- */

struct AsSurface {
  vec3 n;           // object space
  vec3 albedo;
  float rough;
  float material;
};

// Smooth noise around 0.5 (0..1) at `freq` over p, `octaves` of it: each fades to its mean, and is left
// out, as it becomes finer than the pixels (`px` of p wide).
float asFbm(vec3 p, float freq, int octaves, float px, uint salt) {
  float a = 0.0, w = 0.5, tw = 0.0;
  for (int i = 0; i < 5; i++) {
    if (i >= octaves) break;
    float seen = 1.0 - smoothstep(0.25, 0.6, px * freq);
    if (seen > 0.0) a += w * seen * asNoise(p * freq, salt + uint(i)).x;
    tw += w;
    w *= 0.5;
    freq *= 2.13;
  }
  return 0.5 + 0.5 * a / tw;
}

// Three planes the rock breaks along, about square to each other, by its salt.
mat3 asJoints(uint salt) {
  vec3 h = asHash(vec3(3.0, 5.0, 7.0), salt) * 2.0 - 1.0;
  vec3 k = asHash(vec3(11.0, 2.0, 5.0), salt) * 2.0 - 1.0;
  vec3 a = normalize(h + vec3(1e-3));
  vec3 b = normalize(cross(a, k + vec3(0.0, 2e-3, 0.0)));
  return mat3(a, normalize(b + 0.25 * k), normalize(cross(a, b) - 0.2 * h));
}

#ifndef AS_NO_ORE
/* -- Ore -----------------------------------------------------------------------
   Ore as it shows in real rock: seams along fractures, swelling to lenses and
   pinching out, stepping aside at the cracks between blocks, the ore mineral
   with pale gangue through it (more of it the poorer the rock), the rock beside
   them stained by oxidation. Dust and stones cover them where they lie deep;
   ore lies strewn through the broken ground about the seams, which shows from farther off. The rock's vein
   volume (AsteroidProcMesh.bakeVeins) holds x the signed distance across the nearest vein in its half-
   thicknesses (the vein where |x| < 1) and y the distance to it in rock units.
     oreA  rgb the ore mineral's colour, w richness (0 none)
     oreB  x metallic, y the stain's strength
     oreC  rgb the stain's colour
     oreD  rgb the vein's fill (gangue)
     xform the mesh in its vein volume: xyz centre, w scale (0: no veins) */
struct AsOre {
  vec4 a;
  vec4 b;
  vec4 c;
  vec4 d;
  vec4 xform;
};

// The vein volume at the point `p` (object space). `texVeins` is the including shader's.
vec2 asVein(vec3 p, vec4 xform) {
  return textureLod(texVeins, 0.5 * (p / xform.w + xform.xyz) + 0.5, 0.0).xy;
}

// `faceOn` is the cosine between the ground and the way to the eye.
void asOre(inout AsSurface s, inout AsGround g, vec3 p, vec3 px, vec3 py, float foot, float faceOn, float dust,
           float grit, AsOre ore, uint salt) {
  float rich = ore.a.w;
  if (rich <= 0.0 || ore.xform.w <= 0.0) return;
  // Seams wander at a scale finer than their baked paths, and step aside from block to block
  float seen = asSeen(0.1, foot);
  vec3 q = p;
  if (seen > 0.0) {
    vec4 w1 = asNoise(p * 4.3, salt + 201u);
    vec4 w2 = asNoise(p * 13.0, salt + 202u);
    q += seen * (0.006 * w1.yzw + 0.0035 * w2.yzw) + g.shift;
  }
  vec2 v = asVein(q, ore.xform);
  float reach = 0.035 + 0.075 * rich;
  if (v.y > 2.0 * reach && abs(v.x) > 6.0) return;
  // How sharply the surface cuts the sheet: where it runs along it there is no seam but a smear
  // Over a pixel or half a texel of the volume, whichever is wider: the sampler blends its texels in 256 steps, and
  // over less the difference would be none or a whole step, a net of lines on ground seen from close by
  float wide_ = max(1.0, ore.xform.w / (float(textureSize(texVeins, 0).x) * foot));
  float across = max(abs(asVein(q + px * wide_, ore.xform).x - v.x), abs(asVein(q + py * wide_, ore.xform).x - v.x))
               / (foot * wide_);
  float cut = smoothstep(20.0, 70.0, across);
  // Lenses: long stretches pinched out, short ones swollen; their edges broken at every scale the pixels show
  float lens = smoothstep(0.42, 0.66, asFbm(p, 7.3, 3, foot, salt + 211u));
  // The ground a vein runs under, wider about the lenses and in a richer rock: broken up, stained along its
  // cracks, ore strewn through it, and swept barer of dust than the rest. It is what tells an ore rock from afar
  float patch_ = asFbm(p, 13.0, 4, foot, salt + 221u) + 0.2 * (1.0 - g.gap) + 0.12 * (grit - 0.5);
  float width = reach * mix(0.45, 1.15, lens);
  float zone = 1.0 - smoothstep(0.1 * width, width, v.y + 1.6 * width * (0.5 - patch_));
  float bare = mix(1.0 - 0.85 * smoothstep(0.35, 0.85, dust), 1.0, 0.75 * zone) * (1.0 - 0.8 * g.stone);
  float tone = lum(s.albedo);
  float dirt = clamp(0.25 + 5.0 * tone, 0.48, 1.0) * g.shade;  // darker in darker rock: its own dirt is in it
  float stain = min(0.95 * ore.b.y, 0.7) * zone * (0.35 + 0.65 * bare);
  s.albedo = mix(s.albedo, ore.c.rgb * clamp(2.6 * tone, 0.17, 0.7), stain);
  // The seams, never thinner than a pixel sees: fainter instead
  float ragged = 9.0 * (asFbm(p, 70.0, 5, foot, salt + 216u) - 0.5) + 0.3 * (grit - 0.5);
  float half_ = mix(0.25, 0.9 + 0.7 * rich, lens);
  float wide = across * foot;
  float soft = clamp(0.6 * wide, 0.2, 4.0);
  float seam = (1.0 - smoothstep(half_ - soft, half_ + soft, abs(v.x) + ragged * half_)) * cut
             * min(1.0, 1.8 * half_ / max(wide, 1e-3)) * smoothstep(0.0, 0.3, lens)
             * mix(0.65, 1.0, smoothstep(0.35, 0.6, patch_))
             * mix(0.15, 1.0, smoothstep(0.47, 0.545, asFbm(p, 38.0, 5, foot, salt + 241u) + 0.1 * (grit - 0.5)));
  // Ore through the broken ground beside them, in specks and blebs; finer than the pixels, their share of it
  float bleb = asFbm(p, 90.0, 5, foot, salt + 231u) + 0.3 * (grit - 0.5);
  // On ground seen at a slant too: flat specks would be drawn out into lines there
  float mean_ = max(smoothstep(0.004, 0.012, foot), 1.0 - smoothstep(0.3, 0.6, faceOn));
  float speck = mix(smoothstep(0.56, 0.68, bleb), 0.2, mean_);
  float strewn = zone * mix(0.25, 0.9, rich) * mix(0.4, 1.0, lens)
               * max(speck * (1.0 - g.stone), 0.8 * g.stone * step(0.6, g.id));
  float body = max(seam * bare, strewn);
  if (body <= 0.001) return;
  // The mineral in blebs and threads through its gangue
  float share = max(smoothstep(0.66 - 0.3 * rich, 0.78 - 0.3 * rich, bleb), step(seam * bare, strewn));
  vec3 fill = mix(ore.d.rgb, ore.a.rgb, 0.85 * share) * (0.6 + 0.7 * grit) * dirt;
  s.albedo = mix(s.albedo, fill, 0.9 * body);
  // What is too fine to draw still turns the light every way: from afar ore is rougher, or it would look wet
  float matt = smoothstep(0.0005, 0.004, foot);
  s.rough = mix(s.rough, mix(0.6, 0.9, matt), body);
  if (ore.b.x > 0.5 && body * share > 0.45) { s.material = Material_Metal; s.rough = mix(0.4, 0.7, matt); }
}

/* -- The scan view ----------------------------------------------------------------
   A scanned rock as the player's mining scan draws it (PlayerScanView): the ground dark and plain, only its
   form left, the veins glowing where they run. A vein is as bright as the ore a laser takes for hitting the
   rock there (MiningSystem:veinShare), told by brightness alone: pale where it takes all, dim where little.
     spots  xyz the directions the deposit is worked from (YieldComponent:getSpots), `count` of them
     full   the cosine within which of one a laser takes its whole rate (Config.game.mining.veinCos) */
const vec3 kScanGround = vec3(0.010, 0.013, 0.017);
const vec3 kScanDim = vec3(0.03, 0.16, 0.22);
const vec3 kScanBright = vec3(1.1, 1.5, 1.6);

// How much of the laser's gain from hitting a vein there is in the direction `dir` from the middle: 0 to 1.
float asScanShare(vec3 dir, vec4 spots[24], int count, float full) {
  float best = -1.0;
  for (int i = 0; i < min(count, 24); ++i) best = max(best, dot(dir, spots[i].xyz));
  return smoothstep(2.0 * full - 1.0, full, best);
}

// The light of the scanned ground at `p`: `n` the mesh's normal there, `view` the way to the eye.
vec3 asScanLight(vec3 p, vec3 n, vec3 px, vec3 py, vec3 view, float ao, vec4 xform, float share, uint salt) {
  float facing = saturate(dot(n, view));
  vec3 light = kScanGround * (0.35 + 0.65 * facing) * mix(0.5, 1.0, ao);
  if (xform.w <= 0.0) return light;
  float foot = max(max(length(px), length(py)), 1e-7);
  // The seams' own wander (asOre)
  vec4 w1 = asNoise(p * 4.3, salt + 201u);
  vec3 q = p + 0.006 * w1.yzw;
  vec2 v = asVein(q, xform);
  float step_ = max(1.0, xform.w / (float(textureSize(texVeins, 0).x) * foot));
  float across = max(abs(asVein(q + px * step_, xform).x - v.x), abs(asVein(q + py * step_, xform).x - v.x))
               / (foot * step_);
  // How far off the vein's middle along the ground, and a line there no thinner than the pixels show
  float off = abs(v.x) / max(across, 1e-3);
  float wide = max(0.006, 1.2 * foot);
  float near_ = 1.0 - smoothstep(0.02, 0.05, v.y);
  float line = (1.0 - smoothstep(wide, 2.0 * wide, off)) * near_ * min(1.0, 0.006 / wide + 0.45);
  float halo = exp(-v.y / 0.028);
  float glow = line + 0.22 * halo;
  return light + mix(kScanDim, kScanBright, share * share) * glow;
}

#endif

// The widest cell of stones on a rock `metres` in radius (object units): boulders up to a thirtieth of it,
// and no wider than about 60 m.
float asStoneCell(float metres) {
  return min(0.08, 150.0 / max(metres, 1.0));
}

// A field's rock differs from the others of its variant by its own number `own` (-1 to 1): the stretch of the
// pattern on it, and its tint, by `tint` of it.
void asOwn(inout vec4 surfA, inout vec4 surfB, float own, float tint) {
  surfA.y += 37.0 * (own + 1.0);
  surfB.rgb *= 1.0 + tint * own * vec3(1.0, 0.8, 0.6);
}

/* The surface at p, whose mesh normal is n, for a rock `metres` in radius: `px`, `py` how far p moves
   from one pixel to the next, `view` the way from there to the eye,
   `away` how far off that is (object units). `stones` is the widest cell of stones
   (object units), `most` how many sizes of them. A shader that defines AS_NO_ORE has no veins and passes no
   `ore`. */
AsSurface asteroidSurface(vec3 p, vec3 n, vec3 px, vec3 py, vec3 view, float away, float metres, float ao,
                          vec4 surfA, vec4 surfB, vec4 surfC, vec4 surfD, vec4 surfE,
#ifndef AS_NO_ORE
                          AsOre ore,
#endif
                          float stones, int most) {
  AsSurface s;
  uint salt = uint(max(surfA.y, 0.0) * 64.0) * 16u + 40u;
  float foot = max(max(length(px), length(py)), 1e-7);
  // What the layers of cells go by: on ground seen at a slant, a little finer than its longest side
  float fine = clamp(min(length(px), length(py)), 0.6 * foot, foot);
  // At a lower Asteroid Detail a layer needs up to 4 times the pixels to show, and there are fewer sizes of
  // stones: 7, 5 at 0.6, 3 at none. Grit takes the place of those left out
  float detail = saturate(surfA.x);
  float coarse = mix(4.0, 1.0, detail);
  fine *= coarse;
  most = min(most, int(3.5 + 4.0 * detail));
  AsGround g = AsGround(n, n, 0.0, 1.0, 0.0, 1.0, 0.0, 0.0, 1.0, vec3(0.0));

  // Broad patches: what is dusty and what is bare, and the rock's own mottling
  float broad = asFbm(p, 2.1, 4, foot, salt + 1u);

  // Craters, each size a third of the last. A small rock is a splinter too young and hard for many
  float worn = surfD.y * smoothstep(10.0, 400.0, metres);
  float cell = 0.5;
  for (int i = 0; i < 3; ++i) {
    float seen = asSeen(cell, fine);
    if (seen <= 0.0 || worn <= 0.0) break;
    asCraters(g, p, n, cell, worn, surfE.w, seen, salt + 11u + uint(i));
    cell *= 0.34;
  }

  // Where dust stays: gentle ground (seen from the middle), hollows, crater floors
  vec3 up = normalize(p + vec3(0.0, 1e-5, 0.0));
  float lie = dot(g.n, up);
  float hollow = saturate((0.88 - ao) * 2.2);
  float dust = smoothstep(0.3, 0.9, 0.55 * surfA.z + 0.55 * (smoothstep(0.55, 0.97, lie) - 0.5) + 0.3 * hollow
                          + 0.35 * g.floor_ + 1.5 * (broad - 0.5) + 0.1);

  // Bare rock: broken into blocks along its joints, with long cracks across
  float bareRock = (1.0 - dust) * surfD.z;
  mat3 joints = asJoints(salt);
  if (bareRock > 0.02) {
    cell = 0.2;
    for (int i = 0; i < 3; ++i) {
      float seen = asSeen(cell, fine);
      if (seen <= 0.0) break;
      asStones(g, p, view, away, cell, mix(0.3, -0.06, bareRock), 1.0, 0.3 * surfE.x, joints, 0.6, fine, seen,
               salt + 41u + uint(i));
      cell *= 0.4;
    }
    float seen = asSeen(0.1, foot * coarse);
    if (seen > 0.0) asCracks(g, p, 0.24, bareRock, seen, salt + 61u);
    seen = asSeen(0.03, foot * coarse);
    if (seen > 0.0) asCracks(g, p, 0.07, bareRock, seen, salt + 62u);
  }

  // Stones: the smaller, the more of the ground they cover
  float level = mix(-0.06, 0.12, dust) + 0.2 * (0.5 - surfD.x) + 0.06 * bareRock;
  cell = stones;
  for (int i = 0; i < 7; ++i) {
    // On a stone's side seen almost along it, the stones on it would be drawn out into lines
    float seen = asSeen(cell, fine * g.squeeze) * (1.0 - smoothstep(2.5, 6.0, g.squeeze));
    if (seen <= 0.0 || i >= most) break;
    asStones(g, p, view, away, cell, level + 0.12 * g.stone, surfD.x, surfE.x, joints, 0.0, fine, seen,
             salt + 71u + uint(i));
    level -= 0.02;
    cell *= 0.37;
  }

  // What is finer than the pixels on a steep face of a stone is left out there too
  foot *= g.squeeze;

  // Grit: the finest relief the pixels hold, octaves of it that hand over to finer ones. Creased on
  // rock, soft in dust
  float grit = 0.5;
  if (foot < 0.012) {
    float lod = log2(foot * 4.0);
    float at = floor(lod);
    float t = lod - at;
    float hard = saturate(max(1.0 - dust, g.stone));
    vec3 slope = vec3(0.0);
    float a = 0.0;
    for (int i = 0; i < 3; ++i) {
      float f = exp2(-(at + float(i)));
      vec4 w = asNoise(p * f, salt + 151u + uint(int(at) + i + 64));
      float k = i == 0 ? 0.8 * (1.0 - t) : (i == 1 ? mix(1.0, 0.8, t) : t);
      float crease = clamp(-w.x * 5.0, -1.0, 1.0);
      slope += k * w.yzw * mix(1.0, crease, 0.6 * hard);
      a += k * mix(w.x, 0.6 - 2.0 * abs(w.x), hard);
    }
    float near = 1.0 - smoothstep(0.006, 0.012, foot);
    float bump = near * mix(0.035, 0.065, hard);
    g.n = normalize(g.n - bump * asAlong(slope, g.n));
    grit = saturate(0.5 + 0.22 * near * a);
  }

  // Colour: weathered rock and dust near one brightness, fresh rock brighter and less red
  vec3 rock = surfB.rgb * surfB.w;
  vec3 soil = surfC.rgb * surfB.w;
  vec3 c = mix(rock, soil, dust * (1.0 - g.stone));
  c *= 0.72 + 0.56 * broad;
  c *= g.shade * (0.82 + 0.36 * grit);
  // Streaks where dust slid off steep ground
  float steep = (1.0 - smoothstep(0.45, 0.8, lie)) * surfE.y;
  if (steep > 0.0) {
    float streak = asFbm(up + 0.08 * p, 11.0, 2, foot, salt + 171u);
    c *= 1.0 + 0.9 * steep * (streak - 0.42);
  }
  float fresh = g.fresh * surfE.z;
  c = mix(c, vec3(lum(c)) * vec3(1.0, 0.99, 0.97), 0.4 * fresh) * (1.0 + 0.9 * fresh);
  s.albedo = c;
  s.rough = 1.0;
  s.material = Material_Diffuse;

  // Bare metal: an M-type's steep faces, crater walls and some of its stones, rubbed clean in places
  if (surfA.w > 0.0) {
    float metal = 0.5 * surfA.w + 0.9 * (asFbm(p, 4.0, 3, foot, salt + 191u) - 0.5) + 0.35 * (grit - 0.5) - 0.7 * dust
                + 0.35 * (1.0 - smoothstep(0.5, 0.9, lie)) + 0.3 * g.fresh + 0.3 * g.stone * (g.id - 0.5);
    float clean = smoothstep(0.42, 0.7, metal);
    s.albedo = mix(s.albedo, vec3(0.225, 0.217, 0.205) * g.shade * (0.7 + 0.6 * grit), 0.75 * clean);
    s.rough = mix(s.rough, mix(0.5, 0.72, smoothstep(0.0005, 0.004, foot)), clean);
    if (clean > 0.5) s.material = Material_Metal;
  }

#ifndef AS_NO_ORE
  asOre(s, g, p, px, py, foot, dot(view, n), dust, grit, ore, salt);
#endif

  // Frost: thin, in specks and broken patches with the ground showing through, in the shade of hollows,
  // between the stones and under their edges
  if (surfC.w > 0.0) {
    float shade = 0.4 * hollow + 0.2 * g.floor_ + 0.45 * (1.0 - g.gap) + 0.2 * saturate(0.6 - lie);
    float rime = shade + 2.2 * (asFbm(p, 7.0, 3, foot, salt + 181u) - 0.5) + 0.3 * (grit - 0.5) - 0.3 * g.stone;
    float least = 0.75 - 0.35 * surfC.w;
    if (rime > least - 0.8) {
      rime += 1.6 * (asFbm(p, 110.0, 3, foot, salt + 186u) - 0.5);
      float ice = smoothstep(least, 1.15 - 0.3 * surfC.w, rime);
      ice = mix(0.35 * step(least, rime), ice, smoothstep(0.25, 0.55, dot(view, n)));  // flat specks, as the ore's
      s.albedo = mix(s.albedo, vec3(0.29, 0.31, 0.335), 0.55 * ice);
      s.rough = mix(s.rough, mix(0.7, 0.92, smoothstep(0.0005, 0.004, foot)), ice);
    }
  }

  s.albedo *= g.gap;
  s.n = g.n;
  return s;
}

#endif
