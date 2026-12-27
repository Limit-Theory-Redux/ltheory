#ifndef include_planet_canopy
#define include_planet_canopy

/* -- Woods as the ground shows them ----------------------------------------------------------
   The trees and shrubs of a world's woods (include/planet_plants) where none are drawn as such: from near the end of
   the trees' own range out to orbit.
   - While a pixel is smaller than a crown, each tree's crown as the round body it is, of its own height over the
     ground: it hides what is behind it, takes the light by its shape and its boughs, is dark toward its foot and lies
     in the shade of the crown before it. As bright and as uneven as the trees drawn before them.
     A shrub is a dome on the ground with its shadow beside it.
   - Past that their mean: more of the crowns and less of the ground between the lower the eye looks (a crown hides what
     is behind it), that ground in their shade.
   Fragment stage; with `PLANET_GROUND_MARKS` it reads its crowns' places from the cells of include/ground_marks.
---------------------------------------------------------------------------------- */

#include planet_plants

// What a crown sends back of its leaves' light, seen from above: the rest is lost between and beneath them.
const float kCrownDeep = 0.72;

// How the line that runs `ray` along the ground for each cell it climbs meets a crown `wide` and `deep` in half breadth
// and half height (cells), from the place `d` along the ground and `dz` in height off its middle: x how near its middle
// it passes, squared (1 its surface), y how far up from there it leaves the crown (cells).
vec2 crownMeets(vec3 d, float dz, vec3 ray, float wide, float deep) {
  float iw = 1.0 / (wide * wide), id = 1.0 / (deep * deep);
  float a = dot(ray, ray) * iw + id, b = dot(d, ray) * iw + dz * id;
  float near = max(dot(d, d) * iw + dz * dz * id - b * b / a, 0.0);
  return vec2(near, (sqrt(max(1.0 - near, 0.0) * a) - b) / a);
}

#ifdef PLANET_GROUND_MARKS
// The crown that the ground's cell at `p`, moved by `stray`, holds (all in cells, `apart` metres wide): `off` the place
// there from its middle, along the ground; `wide` its half breadth; `mid` its middle's height, some `mid` for the wood.
// `own` the cell's chances. A cell whose middle lies out of the ground's plane is cut small by it, and its crown is as
// much smaller.
struct Crown {
  vec3 off;
  float wide, mid;
};

Crown crownAt(PlanetPoint p, vec3 n, float apart, float radiusM, vec3 stray, float mid, uint salt, out vec3 own) {
  vec3 c = groundCellPlace(p, apart, radiusM, stray, salt, own);
  float aside = dot(c, n);
  return Crown(c - n * aside, mix(0.46, 0.61, own.y) * sqrt(max(1.0 - 1.25 * aside * aside, 0.12)),
               mid * mix(0.74, 1.08, fract(17.3 * own.x + 11.7 * own.y)));
}
#endif

#ifdef PLANET_GROUND_MARKS
// The colour of a fallen leaf by its chance `own`: old ones brown, this year's copper in autumn, a few still yellow.
vec3 fallenLeaf(float own, float autumn) {
  vec3 fresh = mix(vec3(0.16, 0.105, 0.061), vec3(0.23, 0.105, 0.039), autumn);
  vec3 leaf = mix(vec3(0.078, 0.06, 0.043), fresh, smoothstep(0.1, 0.75, own));
  return mix(leaf, vec3(0.29, 0.215, 0.1), smoothstep(0.9, 0.97, own));
}

// A leaf at the place `at` from its middle (cells), turned by `turn`, `reach` long from there to its tip: pointed,
// broadest toward its stalk, a little folded along its rib. x how much it covers, y its light. `soft` its edge's
// width (cells).
vec2 leafShape(vec2 at, float turn, float reach, float soft) {
  float c = cos(turn), s = sin(turn);
  vec2 q = vec2(at.x * c + at.y * s, at.y * c - at.x * s) / reach;
  float edge = max(soft / reach, 0.03), off = abs(q.y);
  float wide = 0.5 * (1.0 - q.x * q.x) * (1.0 - 0.25 * q.x);
  float light = (1.0 + 0.1 * clamp(12.0 * q.y, -1.0, 1.0)) * (1.0 - 0.15 * q.x)
              * mix(0.8, 1.0, smoothstep(0.0, 0.05 + edge, off));
  return vec2(1.0 - smoothstep(-edge, edge, off - wide), light);
}

// `litter` with a layer of leaves on it, two in each cell `metres` wide, one lying over the other, `tone` their light.
// `lie` how many of them lie here (0 none, 1.1 all).
vec3 leavesOn(vec3 litter, PlanetPoint p, float metres, float foot, float radiusM, uint salt, float autumn,
              float tone, float lie) {
  vec3 up = normalize(p.hi + p.lo), own;
  vec4 c = groundCell(p, metres, radiusM, foot, vec3(0.0), salt, own);
  float soft = 0.7 * foot * radiusM / metres;
  // Up to the cell's border, where the volume's texels of two cells blend: there the next cell's leaves lie over them.
  float within = smoothstep(0.07, 0.11 + soft, c.x);
  if (within <= 0.0) return litter;
  vec3 e = normalize(cross(up, vec3(0.31, 0.89, 0.33)));
  vec2 at = vec2(dot(c.yzw, e), dot(c.yzw, cross(up, e)));
  float turn = 6.2831853 * own.y, other = fract(17.3 * own.x + 5.1 * own.z);
  // Which of them lie here goes by a chance of their own.
  vec2 chance = fract(vec2(23.7 * own.y + 7.9 * own.z, 11.3 * own.y + 9.1 * own.x));
  vec2 there = within * smoothstep(-0.06, 0.06, vec2(lie - 0.06) - 0.88 * chance);
  vec2 under = leafShape(at + 0.24 * vec2(cos(2.0 * turn), sin(2.0 * turn)), turn + 1.2 + other, 0.6, soft);
  vec2 over = leafShape(at, turn, mix(0.48, 0.68, own.z), soft);
  litter = mix(litter, fallenLeaf(other, autumn) * (0.72 * tone * under.y), there.y * under.x);
  return mix(litter, fallenLeaf(own.x, autumn) * (tone * over.y), there.x * over.x);
}
#endif

// The ground beneath a wood at `p`: a litter of leaves and needles over the share the crowns shade, mossy in places.
vec3 woodsFloor(vec3 ground, Woods w, PlanetPoint p, float foot, float radiusM, vec3 plant) {
  float broad = groundNoiseValue(p, 2.6, radiusM, foot, 1741u) + 0.8 * groundNoiseValue(p, 0.5, radiusM, foot, 1742u);
  float fine = groundNoiseValue(p, 0.09, radiusM, foot, 1743u);
  vec3 litter = mix(vec3(0.1, 0.072, 0.045), vec3(0.075, 0.058, 0.042), w.conifer) * (1.0 + 0.45 * broad + 0.8 * fine);
  // This autumn's leaves lie on it.
  litter = mix(litter, vec3(0.13, 0.075, 0.032) * (1.0 + 0.3 * broad + 0.9 * fine), 0.7 * w.autumn * (1.0 - w.conifer));
  float moss = 0.6 * smoothstep(0.1, 0.5, broad) * (0.3 + 0.7 * w.conifer);
  litter = mix(litter, plant * vec3(0.4, 0.36, 0.35), moss);
#ifdef PLANET_GROUND_MARKS
  // The leaves themselves, 7 to 12 cm long, lying any way over each other, the hollows between them dark. In places
  // they lie thin, and the soil shows.
  float near = detailFade(foot, radiusM / 0.1);
  if (near > 0.0) {
    float fresh = w.autumn * (1.0 - w.conifer), tone = 1.0 + 0.3 * broad;
    float bare = smoothstep(0.0, 0.6, broad), lie = 1.12 - 0.8 * bare;
    vec3 leaves = leavesOn(mix(0.45, 0.68, bare) * litter, p, 0.085, foot, radiusM, 1744u, fresh, 0.85 * tone, lie);
    leaves = leavesOn(leaves, p, 0.07, foot, radiusM, 1745u, fresh, 1.1 * tone, lie);
    litter = mix(litter, leaves, near * (1.0 - 0.7 * w.conifer) * (1.0 - moss));
  }
#endif
  float strewn = max(smoothstep(0.15, 0.6, w.trees),
                     0.6 * w.autumn * (1.0 - w.conifer) * smoothstep(0.03, 0.3, w.trees));
  return mix(ground, litter, 0.92 * strewn);
}

// The ground `ground` with the woods `w` on it, but for the shares `drawn` of its trees (x) and shrubs (y) that are
// drawn themselves. `n` its direction, `toEye` and `toStar` the ways to the eye and the star (planet frame). `cover`
// how much of what is seen is crowns.
vec3 wooded(vec3 ground, Woods w, vec2 drawn, PlanetPoint p, vec3 n, vec3 toEye, vec3 toStar, float foot,
            float radiusM, vec3 plant, vec3 dry, float snowM, float seed, out float cover) {
  cover = 0.0;
  float trees = w.trees * (1.0 - drawn.x), shrubs = w.shrubs * (1.0 - w.trees) * (1.0 - drawn.y);
  if (trees + shrubs <= 0.0) return ground;
  uint salt = uint(seed * 65535.0) + 1700u;
  float footM = foot * radiusM;
  // Both stand in the clumps gen/terrain_trees has.
  float clumps = detailFade(foot, radiusM / 70.0);
  if (clumps > 0.0) {
    float shrubby = smoothstep(-0.4, 0.4, placeNoiseValue(p, 70.0, radiusM, foot, salt + 908u));
    float treed = smoothstep(-0.35, 0.35, placeNoiseValue(p, 70.0, radiusM, foot, salt + 907u));
    shrubs *= mix(1.0, mix(0.3, 1.7, shrubby), clumps);
    trees *= mix(1.0, mix(0.25, 1.75, treed), clumps * (1.0 - smoothstep(0.35, 0.7, w.trees)));
  }
  float high = max(dot(n, toStar), 0.0), look = max(dot(n, toEye), 0.05);
  // Stands of their own age and kind.
  float stand = groundNoiseValue(p, 420.0, radiusM, foot, salt)
              + 0.6 * groundNoiseValue(p, 95.0, radiusM, foot, salt + 1u);
  vec3 bush = mix(crownColor(plant, 0.0, w.bare, w.autumn, 0.5), dry * 0.32, 0.4);
  vec3 crown = mix(crownColor(plant, 0.0, w.bare, w.autumn, saturate(0.5 + 0.5 * stand)),
                   crownColor(plant, 1.0, 0.0, 0.0, saturate(0.5 + 0.5 * stand)), w.conifer);
  crown = mix(crown, mix(crown, dry * 0.3, 0.25), w.umbrella);
  // Its bark shows between the leaves (material/planet_tree).
  crown = mix(crown, vec3(0.12, 0.1, 0.085), 0.1 * (1.0 - w.bare));
  float caught = smoothstep(0.0, 0.15, snowM) * mix(mix(0.35, 0.1, w.bare), 0.35, w.conifer);
  crown = mix(crown, kOldSnow, caught);
  bush = mix(bush, kOldSnow, smoothstep(0.1, 0.8, snowM));

  vec3 seen = ground;
  if (shrubs > 0.0) {
    float share = woodsShade(shrubs, 1.0, 1.4, look);
    vec3 under = seen;
    seen = mix(under * (1.0 - 0.6 * woodsShade(shrubs, 1.0, 1.4, high)), bush * kCrownDeep, share);
    cover = share;
#ifdef PLANET_GROUND_MARKS
    float mixed = smoothstep(0.3, 0.8, footM / 1.6);
    if (mixed < 1.0) {
      vec3 own;
      vec4 c = groundCell(p, 2.2, radiusM, foot, vec3(0.0), salt + 9u, own);
      // The bush at the cell's middle, and its shade on the side away from the star.
      vec3 out0 = c.yzw - n * dot(c.yzw, n);
      vec3 away = normalize(toStar - n * high + vec3(1e-5));
      float wide = mix(0.24, 0.42, own.y), soft = 0.05 + 0.5 * footM / 2.2;
      float stands = own.x < min(1.8 * shrubs, 1.0) ? 1.0 : 0.0;
      float dome = stands * (1.0 - smoothstep(wide - soft, wide + soft, length(out0)));
      float dark = stands * (1.0 - smoothstep(wide - soft, wide + soft, length(out0 + 0.7 * wide * away)));
      seen = mix(mix(under * (1.0 - 0.65 * dark), bush * mix(0.45, 0.85, own.z), dome), seen, mixed);
      cover = mix(dome, cover, mixed);
    }
#endif
  }
  if (trees > 0.0) {
    float broad = w.crown;
    float far = smoothstep(0.3, 0.8, footM / broad);
#ifndef PLANET_GROUND_MARKS
    far = 1.0;
#endif
    float share = woodsShade(trees, w.height, broad, look), shade = woodsShade(trees, w.height, broad, high);
    // As bright as the trees drawn near the eye: less under a low star, which leaves more of them in each other's
    // shade.
    vec3 lit = crown * mix(0.58, 0.72, smoothstep(0.0, 0.8, high));
    // An eye looking toward the star sees the crowns' shaded sides, one with the star behind it their lit ones.
    float facing = dot(toEye - n * dot(toEye, n), toStar - n * high);
    // What comes through its leaves, a yellower green, toward an eye that looks toward the star most
    // (material/planet_tree); needles let little through.
    float dried = w.autumn * (1.0 - w.conifer);
    vec3 through = mix(vec3(0.95, 1.0, 0.45), vec3(1.0, 0.8, 0.35), dried) * (1.0 - w.bare) * (1.0 - 0.65 * w.conifer)
                 * (1.0 - 0.75 * dried) * (0.45 + 0.5 * pow(saturate(-dot(toEye, toStar)), 3.0)) / max(high, 0.25);
    vec3 mean = mix(seen * (1.0 - 0.7 * shade), lit * (1.08 + 0.27 * facing + (0.25 - 0.15 * facing) * through), share);
    vec3 fine = mean;
    float fineShare = share;
#ifdef PLANET_GROUND_MARKS
    if (far < 1.0) {
      float apart = 1.05 * broad;
      // As many of the cells hold a tree as cover the ground so far: a crown fills some four fifths of its cell.
      float held = min(trees / 0.8, 1.0);
      float deep = w.height * mix(mix(0.32, 0.14, w.umbrella), 0.42, w.conifer) / apart, mid = w.height / apart - deep;
      float soft = 0.06 + 0.6 * footM / apart;
      // Down the line of sight through the crowns' heights, front to back.
      vec3 sight = (toEye - n * dot(toEye, n)) / max(look, 0.15);
      vec3 sun = (toStar - n * high) / max(high, 0.12);
      vec3 tops = vec3(0.0);
      float dome = 0.0;
      for (int i = 0; i < 5; ++i) {
        float z = mid + deep * (0.9 - 0.375 * float(i));
        vec3 own;
        Crown c = crownAt(p, n, apart, radiusM, sight * z, mid, salt + 4u, own);
        if (own.x >= held) continue;
        vec2 meets = crownMeets(c.off, z - c.mid, sight, c.wide, deep);
        if (meets.x > 1.8) continue;
        // Its boughs, where it is met: its side faces the eye, so a pixel is as narrow on it as it is across.
        float over = (z + meets.y) * apart / radiusM;
        PlanetPoint met = PlanetPoint(p.hi, p.lo + sight * over);
        float boughs = groundNoiseValue(met, 0.28 * broad, radiusM, foot * max(look, 0.15), salt + 5u);
        float edge = sqrt(meets.x) + 0.25 * boughs;
        float shows = (1.0 - dome) * (1.0 - smoothstep(1.0 - soft, 1.0 + 0.6 * soft, edge));
        if (shows <= 0.0) continue;
        // Off the crown's middle there, along the ground and in height.
        vec3 at = c.off + sight * meets.y;
        float up = z + meets.y - c.mid;
        // The star's light on it to that on level ground, the sky's, and what comes through its leaves.
        float strikes = dot(normalize(at / (c.wide * c.wide) + n * up / (deep * deep)), toStar);
        vec3 light = 0.4 + 0.7 * min(max(strikes, 0.0) / max(high, 0.25), 2.0)
                   + (0.1 + 0.6 * max(-strikes, 0.0)) * through;
        // The crown next to it toward the star shades it.
        vec3 nextOwn;
        vec3 reach = sun * min(1.0, 0.95 / max(length(sun), 1e-3));
        Crown next = crownAt(p, n, apart, radiusM, sight * (z + meets.y) + reach, mid, salt + 4u, nextOwn);
        vec3 off = next.off - reach;
        float passes = sqrt(crownMeets(off, up + c.mid - next.mid, sun, next.wide, deep).x);
        float dark = nextOwn.x < held && dot(off, sun) < -0.3 * length(sun) ? 1.0 - smoothstep(0.6, 1.1, passes) : 0.0;
        // (1.4: such crowns send back as much together as their mean does.)
        tops += shows * 1.4 * light * mix(0.75, 1.25, own.z) * mix(0.25, 1.0, smoothstep(-0.4, 1.0, up / deep))
              * (1.0 - 0.5 * dark) * max(1.0 + 0.9 * boughs, 0.2);
        dome += shows;
        if (dome > 0.95) break;
      }
      // Between them the ground in their shade, and the dark sides of the crowns farther back: lighter ones for a low
      // eye, whose sight passes over more of them.
      vec3 between = mix(seen * (1.0 - 0.75 * shade), mix(0.5, 0.12, smoothstep(0.1, 0.35, look)) * lit, share);
      fine = between * (1.0 - dome) + lit * tops;
      fineShare = max(dome, share);
    }
#endif
    seen = mix(fine, mean, far);
    cover = mix(cover, 1.0, mix(fineShare, share, far));
  }
  return seen;
}

#endif
