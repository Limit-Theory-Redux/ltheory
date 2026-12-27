#ifndef include_planet_weather
#define include_planet_weather

/* -- A terrain world's weather ----------------------------------------------------------------------------
   Its clouds near the eye, and what falls from them or fills the air under them: one weather for the ground
   (include/planet_surface), the sky over it (material/atmosphere) and the drops round the eye
   (vertex/weather_fall), all from the place and the time alone.
   - Where: the cloud field of its surface's map (gen/planet's z), carried round the planet by its winds: two
     layers of it, each turning as a whole about an axis of its own, so no wind draws the clouds out into streaks
     however long it blows, and where the layers meet clouds form and dissolve over the days. Clouds
     lie where the field is over the level its cover sets; it rains where the field is over a higher one, the
     level its climate's rain sets (as often as the year's rain takes to fall), so rain is always under cloud.
     Dust and mist have fields of their own (the same map, turned), dust in dry climates and mist in wet cool ones.
     Its cyclones gather that field into their spiral bands (`cyclones`). Within it the clouds take their own
     structure from the noise volume (gen/cloud_noise) at seven sizes, each swept round (`cloudPaint`): smooth fronts
     and streaks at the great sizes, fields of puffs at the small, each size as far as a pixel resolves it.
   - Clouds: from below `cloudsStand`'s height a layer from `cloudBase` to `kCloudDepth` over it, its cover that
     structure's broad part, its shape the same volume's, marched along the view ray (light/clouds). Its light:
     the star's through the cloud toward it, spread by scattering many times (Wrenninge et al. 2013's octaves), and
     the sky's.
   - Rain, dust and mist: haze of their own depths over the ground, in closed form.

   Lengths in metres, directions in the planet's frame. The including shader declares, by these names:
     samplerCube surface, climate; sampler3D cloudNoise; float clouds, cloudDepth, ocean, hasClimate, season, seed;
     vec3 weatherOften (how often it rains, blows dust and lies under mist, against the usual: 1);
     vec4 weatherTurn (how far the layers have turned: the first's cosine and sine, the second's);
     float eyeGroundM (the ground's height under the eye, as the terrain is drawn there: `PlanetTerrain`);
   and includes math, noise, planet_height and planet_climate first.
----------------------------------------------------------------------------- */

const float kCloudBaseM = 1300.0;    // their base over low ground
const float kCloudDepthM = 1900.0;   // the layer's depth: the tallest clouds'
const float kCloudTileM = 7000.0;    // the noise volume's side
const float kCloudDense = 0.014;     // a dense cloud's extinction (per metre)
const float kCloudBack = 0.11;       // how much light a cloud sends back for each unit of its depth (drops: g 0.85)
const float kCloudFarM = 130000.0;   // how far they are marched: about their base's horizon
const int kCloudSteps = 128;         // samples a ray at most
const float kCloudGapM = 500.0;      // how far off a cloud's surface may lie for each unit its billows fall short of it
const float kMistPerM = 4.5e-3;      // the thickest mist's extinction on the ground (per metre)
const float kMistDeepM = 70.0;       // and the height it thins over
const float kRainRate = 2.0;         // mm an hour: rain's usual where it falls gently
const float kSnowRate = 0.6;         // and snow's, as water
// The mean of `weatherAt`'s fall over where it falls, against the usual (its storms' share of it).
const float kFallMean = 2.1;

// How far from the mean of a normal field (in its deviations) the level lies that `share` of it is below.
float normalLevel(float share) {
  share = clamp(share, 0.001, 0.999);
  return 4.91 * (pow(share, 0.14) - pow(1.0 - share, 0.14));
}

// The level that `share` of the clouds' field (`cloudPlace`) lies below, and of its map alone (one layer of it):
// their means and deviations over a world.
float cloudLevel(float share) {
  return 0.495 + 0.076 * normalLevel(share);
}

float mapLevel(float share) {
  return 0.499 + 0.098 * normalLevel(share);
}

// A direction turned about the planet's axis by the angle whose cosine and sine are `turn`.
vec3 turned(vec3 p, vec2 turn) {
  return vec3(turn.x * p.x - turn.y * p.z, p.y, turn.y * p.x + turn.x * p.z);
}

vec3 turned(vec3 p, float angle) {
  return turned(p, vec2(cos(angle), sin(angle)));
}

// The world's cyclones: how many, spaced along a storm track in each hemisphere, and the share of the way from the
// equator to a pole they keep to.
const int kCyclones = 14;
const vec2 kCycloneBelt = vec2(0.52, 0.86);
// A cyclone's cloud lies in one broad band, on a spiral that opens by the tangent `kCyclonePitch` and starts at its
// tail, trailing toward the equator and the west, `kCycloneTail` of its reach out: 13 degrees and about 0.74 of a
// 20 degree disc, as in the mean of 200 Atlantic storms (Dacre et al. 2012). Beside it a slot of dry air winds in.
const float kCyclonePitch = 0.227;
const float kCycloneTail = 0.74;
const float kCycloneFrom = -2.62;  // the tail's direction (radians from east, toward the pole)
const float kCycloneCloud = 0.15;  // how much its band and its dry air move the clouds' field
const float kCycloneTurn = 1.1;    // how far its winds have turned the clouds at its heart (radians)
// What a cyclone reaches at most, by its belt and its size (`cyclones`): how near the equator, and how far round the
// planet to either side of its middle (radians); and how far that lies from the start of its share of the belt.
const float kCycloneLeast = 0.14;
const float kCycloneWide = 0.88;
const float kCycloneStray = 0.6 * TAU / float(kCyclones / 2);

// What the cyclones do at a place.
struct Cyclones {
  vec3 p;       // where their winds bring its clouds from
  float cloud;  // how much more cloud (below 0 less) they gather there (the clouds' field's)
  float hold;   // how much of the weather there is theirs, 0..1
  float drawn;  // how much finer across the winds what they turned shows
};

// The band of a cyclone at `r` of its reach and `round0` radians along from its tail's direction toward its head:
// 0..1. It narrows toward its tail, is sharper toward the dry air, and fades out at `tip` radians from the tail.
float cycloneBand(float r, float round0, float tip) {
  float far = log(max(r, 0.004) / kCycloneTail);
  float turn = floor((-far / kCyclonePitch - round0) / TAU);
  float band = 0.0;
  for (int k = 0; k < 2; ++k) {
    // A turn of the spiral, and how far from its middle the place lies (in the radius's logarithm).
    float along = round0 + TAU * (turn + float(k));
    if (along < 0.0) continue;
    float off = far + kCyclonePitch * along;
    off /= (off < 0.0 ? 0.34 : 0.46) * mix(0.62, 1.0, smoothstep(0.3, 2.2, along));
    band += exp(-off * off) * smoothstep(0.0, 0.9, along) * mix(0.72, 1.0, smoothstep(0.6, 2.2, along))
          * (1.0 - smoothstep(tip - 1.2, tip + 0.6, along));
  }
  return min(band, 1.0);
}

// The cyclones at `n`: each turns the clouds a little round its middle, against the clock in the north and with it in
// the south, and gathers them into its band.
Cyclones cyclones(vec3 n) {
  Cyclones here = Cyclones(n, 0.0, 0.0, 1.0);
  if (abs(n.y) < kCycloneLeast) return here;
  uint salt = 3300u + floatBitsToUint(seed);
  // Only its own hemisphere's reach a place, and of those only the ones round its longitude.
  float side = n.y > 0.0 ? 1.0 : -1.0;
  float round1 = atan(n.z, n.x) + kCycloneWide;
  for (int i = n.y > 0.0 ? 0 : 1; i < kCyclones; i += 2) {
    float from = round1 - TAU * float(i / 2) / float(kCyclones / 2);
    if (from - TAU * floor(from / TAU) > 2.0 * kCycloneWide + kCycloneStray) continue;
    vec3 at = cellHash(vec3(float(i), 7.0, 3.0), salt);
    float y = side * mix(kCycloneBelt.x, kCycloneBelt.y, at.x);
    float round0 = TAU * (float(i / 2) + 0.6 * at.y) / float(kCyclones / 2);
    vec3 c = vec3(sqrt(1.0 - y * y) * vec2(cos(round0), sin(round0)), y).xzy;
    float reach = mix(0.2, 0.4, at.z);
    float r2 = 2.0 * (1.0 - dot(n, c)) / (reach * reach);
    if (r2 >= 1.0) continue;
    vec3 own = cellHash(vec3(float(i), 7.0, 3.0), salt + 1u);
    vec3 east = normalize(vec3(c.z, 0.0, -c.x));
    vec2 out0 = vec2(dot(n, east), side * dot(n - c, cross(c, east)));
    float direction = atan(out0.y, out0.x) + own.x - 0.5 - kCycloneFrom;
    direction -= TAU * floor(direction / TAU);
    // Smooth noise bends the band, so no two are alike and none is a drawn curve.
    float bend = gradNoise(n * 9.0, 3180u);
    float r = sqrt(r2);
    // The older ones have wound their heads round their middles.
    float band = cycloneBand(r * exp(0.16 * bend + 0.07 * gradNoise(n * 22.0, 3181u)), direction,
                             mix(4.8, 10.0, own.z * own.z));
    float hold = (1.0 - smoothstep(0.5, 1.0, r + 0.12 * bend)) * mix(0.75, 1.0, own.y);
    here.hold = max(here.hold, hold);
    here.cloud += kCycloneCloud * hold * (1.5 * band - 0.5);
    float t = 1.0 - r2, angle = -side * kCycloneTurn * t * t * t, ca = cos(angle), sa = sin(angle);
    here.drawn += 3.0 * kCycloneTurn * t * t * r2;
    here.p = here.p * ca + cross(c, here.p) * sa + c * (dot(c, here.p) * (1.0 - ca));
  }
  return here;
}

// A place among the clouds: where the winds bring its clouds from, turned with their first layer, and their field
// there.
struct CloudPlace {
  vec3 p;
  float field;
  float drawn;  // `Cyclones`
  float hold;   // `Cyclones`
  float map;    // the field of the map alone, without the cyclones
};

// The map's own cloud field at `p` (turned with the first layer), both its layers turned as far as `turn`.
float cloudMap(vec3 p, float lod, vec4 turn) {
  vec3 back = turned(p, vec2(turn.x, -turn.y));
  return 0.7 * textureLod(surface, p, lod).z + 0.3 * textureLod(surface, turned(back.yzx, turn.zw), lod).z;
}

float cloudMapLod(float footprint) {
  return max(log2(max(footprint, 1e-9) * float(textureSize(surface, 0).x) / 1.6), 0.0);
}

// How many times farther off than `apart` a texture of texels `texel` wide is read for its rise over `apart` (the same
// unit). Between texels it is a straight line, so its rise over less than one jumps at every texel's edge, and light
// taken from it shows their grid; over one and a half of them it is smooth.
float smoothReach(float apart, float texel) {
  return max(1.5 * texel / max(apart, 1e-9), 1.0);
}

// The place whose cyclones are `storms`, its field as fine as `footprint` (radians; 0: as fine as its map is) shows it,
// the layers turned as far as `turn` (`weatherTurn`).
CloudPlace cloudPlace(Cyclones storms, float footprint, vec4 turn) {
  float map = cloudMap(storms.p, cloudMapLod(footprint), turn);
  // Where a cyclone holds the weather its own band shows, with less of what lay there before.
  return CloudPlace(storms.p, mix(map, 0.5, 0.5 * storms.hold) + storms.cloud, storms.drawn, storms.hold, map);
}

// The place of `n`, a little way from `at`: its field for its rise from there (`smoothReach`).
CloudPlace cloudPlaceBeside(CloudPlace at, vec3 n, float footprint) {
  Cyclones storms = cyclones(turned(n, weatherTurn.xy));
  vec3 apart = storms.p - at.p;
  float lod = cloudMapLod(footprint);
  float reach = smoothReach(length(apart), 2.0 * exp2(lod) / float(textureSize(surface, 0).x));
  float map = at.map + (cloudMap(at.p + reach * apart, lod, weatherTurn) - at.map) / reach;
  return CloudPlace(storms.p, mix(map, 0.5, 0.5 * storms.hold) + storms.cloud, storms.drawn, storms.hold, map);
}

// The place of `n`.
CloudPlace cloudPlace(vec3 n, float footprint, vec4 turn) {
  return cloudPlace(cyclones(turned(n, turn.xy)), footprint, turn);
}

CloudPlace cloudPlace(vec3 n, float footprint) {
  return cloudPlace(n, footprint, weatherTurn);
}

CloudPlace cloudPlace(vec3 n) {
  return cloudPlace(n, 0.0);
}

// The clouds' own structure: the sides of the noise volume at its seven sizes (radians), how far each moves the
// field's level (its deviation), how far the winds sweep each round, and how much of each is billows. The great ones
// are smooth and drawn out along the latitudes, as fronts and streaks of high cloud are; only small clouds are puffs,
// swept less the smaller they are: a fine structure swept as far as the great ones would be combed into hairs.
const int kPaintSizes = 7;
const float kPaintTile[7] = float[7](0.9, 0.25, 0.065, 0.017, 0.0045, 0.0012, 0.00032);
const float kPaintDeep[7] = float[7](0.05, 0.042, 0.034, 0.03, 0.026, 0.024, 0.022);
const float kPaintSweep[7] = float[7](0.35, 0.24, 0.08, 0.025, 0.008, 0.003, 0.001);
// And in the still air of a high: its decks' great shapes are weaker, their cells (10 to 100 km wide) stronger.
const float kPaintStill[7] = float[7](0.8, 0.7, 1.1, 1.5, 1.2, 1.0, 1.0);
const float kPaintPuffs[7] = float[7](0.0, 0.15, 0.5, 0.85, 1.0, 1.0, 1.0);
// And seen from high up, where whole weather systems lie in view: each size is as much weaker than the last as clouds'
// brightness is from space (its spectrum falls as the wavenumber's -5/3 power, so a size's strength as the cube root of
// it). As strong as one another, they would break a system up into even blotches.
const float kPaintAfar[7] = float[7](1.2, 1.05, 0.8, 0.6, 0.45, 0.35, 0.25);
const float kPaintDrawn = 1.6;
// The means and deviations of the volume's billows and of its smooth noise.
const float kPaintMean = 0.669;
const float kPaintSpread = 0.126;
const float kSmoothMean = 0.5;
const float kSmoothSpread = 0.178;
// The structure the marched clouds' cover holds (radians): what is finer is the shape of the clouds themselves.
const float kPaintBroad = 0.0006;

const float kCloudTexels = 128.0;  // the volume's texels a side (`CloudNoise`)

// The noise volume at a tile's side `tile`, as fine as `footprint` resolves (both radians).
vec4 paintVolume(vec3 p, float tile, float footprint) {
  return textureLod(cloudNoise, p / tile, max(log2(footprint * kCloudTexels / tile), 0.0));
}

// `paintVolume` smooth past its texels: a cubic B-spline over 4 x 4 x 4 of them in 8 reads (Sigg and Hadwiger 2005),
// where a pixel is so much finer than one that the straight lines between them would show as rows of folds.
vec4 paintSmooth(vec3 p, float tile, float footprint) {
  float fine = 1.0 - smoothstep(0.35, 0.7, footprint * kCloudTexels / tile);
  vec4 straight = paintVolume(p, tile, footprint);
  if (fine <= 0.0) return straight;
  vec3 at = p / tile * kCloudTexels - 0.5, i = floor(at), f = at - i, g = 1.0 - f;
  vec3 w0 = g * g * g / 6.0, w1 = 2.0 / 3.0 - 0.5 * f * f * (2.0 - f);
  vec3 w3 = f * f * f / 6.0, w2 = 1.0 - w0 - w1 - w3;
  vec3 a = w0 + w1, b = w2 + w3;
  vec3 near = (i - 0.5 + w1 / a) / kCloudTexels, far = (i + 1.5 + w3 / b) / kCloudTexels;
  vec4 v = vec4(0.0);
  for (int k = 0; k < 8; ++k) {
    vec3 up = vec3(float(k & 1), float((k >> 1) & 1), float(k >> 2)), share = mix(a, b, up);
    v += share.x * share.y * share.z * textureLod(cloudNoise, mix(near, far, up), 0.0);
  }
  return mix(straight, v, fine);
}

// Each size of the clouds' structure lies turned its own way, so no two of their lattices, nor the latitudes, line up:
// rows of like tufts would show.
vec3 paintTurned(vec3 p, int k) {
  int way = k % 3;
  if (way == 0) return vec3(dot(p, vec3(0.36, 0.48, -0.8)), dot(p, vec3(-0.8, 0.6, 0.0)),
                            dot(p, vec3(0.48, 0.64, 0.6)));
  if (way == 1) return vec3(dot(p, vec3(0.7358, -0.6, -0.3140)), dot(p, vec3(0.5518, 0.8, -0.2355)),
                            dot(p, vec3(0.3925, 0.0, 0.9198)));
  return vec3(dot(p, vec3(0.2, 0.7483, 0.6325)), dot(p, vec3(0.9661, -0.2582, 0.0)),
              dot(p, vec3(0.1633, 0.6111, -0.7746)));
}

// Its billows, about their mean.
float paintNoise(vec3 p, float tile, float footprint) {
  return paintVolume(p, tile, footprint).x - kPaintMean;
}

// The slopes of smooth noise at two sizes at `p` (a direction), which sweep a closed deck's structure. They are
// computed rather than read from the volume, whose values' steps would shear the clouds along flat cuts.
vec3 cloudSlopes(vec3 p, float fine) {
  vec3 a = p * 4.4, b = p * 9.7 + 31.3;
  vec3 ca = floor(a), cb = floor(b);
  return 0.14 * gradNoiseDAt(ca, a - ca, 3170u).yzw + fine * gradNoiseDAt(cb, b - cb, 3171u).yzw;
}

// The winds among the clouds at `p`: xyz how they sweep them round, w how hard they blow there (0..1). They sweep along
// the level lines of smooth noise, so they wind the clouds without gathering them into rings, at three sizes, each
// strong in some regions and still in others, so no two regions share a wave. Under the still air of the highs between
// them the clouds close to decks of cells.
vec4 cloudWinds(vec3 p) {
  uint salt = 3170u + floatBitsToUint(seed);
  vec3 a = p * 2.1 + 7.7, b = p * 5.3 + 31.3, c = p * 12.1 + 59.9;
  vec3 ca = floor(a), cb = floor(b), cc = floor(c);
  vec4 broad = gradNoiseDAt(ca, a - ca, salt), middle = gradNoiseDAt(cb, b - cb, salt + 1u);
  float blows = smoothstep(-0.3, 0.35, broad.x);
  // (Swept farther by the finer ones, a band of cloud would fold over itself, again and again.)
  vec3 slopes = 0.3 * broad.yzw + 0.085 * blows * middle.yzw
              + 0.02 * smoothstep(-0.05, 0.4, middle.x) * gradNoiseDAt(cc, c - cc, salt + 2u).yzw;
  return vec4(cross(p, slopes), blows);
}

// How thick a cloud seen from far over it is (its optical depth), `deep` into it: a thin veil at its edges. An Earth's:
// a world's own are `cloudDepth` as thick.
float cloudThick(float deep) {
  float in0 = max(deep + 0.07, 0.0);
  return 32.0 * in0 * in0 + 2.0 * in0;
}

// How much of what lies behind them a world's clouds hide where they are closed (0..1).
float cloudHides() {
  return 1.0 - exp(-12.0 * cloudDepth);
}

struct CloudPaint {
  float cover;  // 0..1
  float deep;   // how far into the clouds it lies: below 0 outside them, about 0.35 in their thickest
};

// The clouds where the field stands `d` over the level they begin at and their own structure adds `own`, `still` the
// air there, `amount` of the sky covered.
CloudPaint cloudPainted(float d, float own, float still, float amount) {
  // In still air the clouds are a deck soon after they begin, its cells' borders thin rather than open.
  float deck = still * smoothstep(-0.02, 0.05, d);
  own = (own < 0.0 ? 1.0 - 0.65 * deck : 1.0) * own + 0.05 * deck - 0.012 * (1.0 - deck);
  // Deep in a weather system its clouds close up.
  if (d > 0.0) own = max(own, -1.1 * d - 0.1);
  float deep = d + own;
  return CloudPaint(smoothstep(-0.05, 0.11, deep) * smoothstep(0.0, 0.05, amount), deep);
}

// The clouds at `at` where `amount` of the sky is covered, seen as fine as `footprint` (radians), and those `beside`
// them at `to` (`cloudPlaceBeside`), where that lies elsewhere.
CloudPaint cloudPaint(CloudPlace at, CloudPlace to, float amount, float footprint, out CloudPaint beside) {
  float level = cloudLevel(1.0 - amount), d = at.field - level, dTo = to.field - level;
  beside = CloudPaint(0.0, min(dTo, -0.3));
  if (max(d, dTo) < -0.3 || amount <= 0.0) return CloudPaint(0.0, min(d, -0.3));
  vec4 winds = cloudWinds(at.p);
  float still = (1.0 - winds.w) * (1.0 - at.hold);
  float afar = smoothstep(2e-5, 1.5e-4, footprint);
  footprint *= at.drawn;
  vec3 step = to.p - at.p;
  float apart = length(step), own = 0.0, ownTo = 0.0;
  for (int k = 0; k < kPaintSizes; ++k) {
    // (A pixel nearly as wide as all its billows sees their mean.)
    if (footprint > 0.4 * kPaintTile[k]) break;
    float puffs = mix(kPaintPuffs[k], 1.0, k > 1 ? still : 0.0);
    vec3 drawn = vec3(1.0, mix(kPaintDrawn, 1.0, puffs), 1.0), q = at.p + kPaintSweep[k] * winds.xyz;
    vec4 v = paintSmooth(paintTurned(q * drawn, k), kPaintTile[k], footprint);
    // (A cyclone's band is its great structure: the two greatest sizes give way to it.)
    float share = kPaintDeep[k] * (k < 2 ? 1.0 - 0.5 * at.hold : 1.0) * mix(1.0, kPaintStill[k], still)
                * mix(1.0, kPaintAfar[k], afar);
    float high = share * mix((v.w - kSmoothMean) / kSmoothSpread, (v.x - kPaintMean) / kPaintSpread, puffs);
    own += high;
    ownTo += high;
    if (apart > 0.0) {
      float reach = smoothReach(apart, max(kPaintTile[k] / kCloudTexels, footprint));
      vec4 w = paintVolume(paintTurned((q + reach * step) * drawn, k), kPaintTile[k], footprint)
             - paintVolume(paintTurned(q * drawn, k), kPaintTile[k], footprint);
      ownTo += share * mix(w.w / kSmoothSpread, w.x / kPaintSpread, puffs) / reach;
    }
  }
  beside = cloudPainted(dTo, ownTo, still, amount);
  return cloudPainted(d, own, still, amount);
}

CloudPaint cloudPaint(CloudPlace at, float amount, float footprint) {
  CloudPaint beside;
  return cloudPaint(at, at, amount, footprint, beside);
}

// A closed deck's billows: how high each size stands and how far it is swept, up the slopes, so it gathers into swirls.
const float kDeckDeep[7] = float[7](0.045, 0.04, 0.032, 0.027, 0.027, 0.028, 0.024);
const float kDeckSweep[7] = float[7](0.3, 0.4, 0.42, 0.18, 0.12, 0.06, 0.03);

// A closed deck's tops at `n` (a cloud deck, a giant's bands): x how high they stand against their mean (about -1 to
// 1), y how much of the star's light toward `star` they take by their shape (about 1). The clouds' own structure,
// drawn out `drawn` times along the winds round the axis and swept by its broadest billows; as fine as `footprint`
// (radians).
vec2 deckTops(vec3 n, vec3 star, float drawn, float footprint) {
  vec3 along = vec3(1.0, drawn, 1.0);
  vec3 p = n * along;
  vec3 ahead = normalize(n + star * max(0.003, 1.5 * footprint)) - n;
  float apart = length(ahead);
  vec3 sweep = cloudSlopes(p, 0.07);
  float here = 0.0, rise = 0.0, share = 1.0;
  for (int k = 0; k < kPaintSizes; ++k) {
    if (footprint > kPaintTile[k]) break;
    vec3 swept = kDeckSweep[k] * sweep;
    float reach = smoothReach(apart, max(kPaintTile[k] / kCloudTexels, footprint));
    float high = paintNoise(p + swept, kPaintTile[k], footprint);
    here += share * kDeckDeep[k] * high;
    rise += share * kDeckDeep[k] / reach
          * (paintNoise(p + reach * ahead * along + swept, kPaintTile[k], footprint) - high);
    share *= 0.7;  // a deck's great swirls stand out of its billows
  }
  float scale = 8.0 / kPaintSpread;
  return vec2(clamp(scale * here, -1.0, 1.0), clamp(1.0 - 0.5 * scale * rise, 0.7, 1.2));
}

// A giant's bright high clouds at `n`, where they cover `amount` of it, as fine as `footprint` (radians): soft threads
// drawn out along its latitudes, 100 km wide or so on a Neptune, gathered in groups round its middle latitudes; its
// equator and poles lie quiet (as on Neptune: Smith et al. 1989).
CloudPaint giantClouds(vec3 n, float amount, float footprint) {
  if (amount <= 0.0) return CloudPaint(0.0, -0.3);
  vec3 p = turned(n, weatherTurn.xy);
  float lat = abs(p.y);
  float belt = smoothstep(0.15, 0.4, lat) * (1.0 - smoothstep(0.7, 0.9, lat));
  float group = paintNoise(p + vec3(0.41, 0.17, 0.66), 2.3, footprint) / kPaintSpread;
  // The threads bend gently, and each group's a little aslant.
  p.y += 0.05 * paintNoise(p * vec3(1.0, 2.0, 1.0), 1.7, footprint);
  vec3 s = p * vec3(1.0, 14.0, 1.0);
  float across = 8.0 * footprint;
  float threads = (0.62 * paintNoise(s, 1.9, across) + 0.3 * paintNoise(s + 0.37, 0.7, across)
                   + 0.16 * paintNoise(s + 0.71, 0.23, across)) / kPaintSpread;
  float deep = 0.6 * threads + 0.75 * group + 1.4 * (belt - 0.6) - normalLevel(1.0 - amount);
  float cover = smoothstep(-0.1, 1.7, deep);
  return CloudPaint(0.9 * cover, 0.35 * cover);
}

// The cover (0..1) at `at` where `amount` of the sky is covered, as the clouds near the eye have it: as much as the
// same clouds hide from far over them, so a sky closes only where they are thick, and breaks up round it.
float cloudCover(CloudPlace at, float amount, float span);

float cloudCover(CloudPlace at, float amount) {
  return cloudCover(at, amount, 0.0);
}

// And over a stretch `span` (radians) of a ray's way through them, the gaps too small to follow along it left out.
float cloudCover(CloudPlace at, float amount, float span) {
  CloudPaint c = cloudPaint(at, amount, max(kPaintBroad, 0.4 * span));
  return c.cover <= 0.0 ? 0.0 : 1.0 - exp(-cloudThick(c.deep));
}

// How far a world's clouds stand over its ground (1) rather than lie painted on it (0), the eye `altM` over its sea.
float cloudsStand(float altM) {
  return 1.0 - smoothstep(15000.0, 30000.0, altM);
}

struct Weather {
  float field;   // the cloud field
  float amount;  // how much of the sky its climate covers
  float rain;    // what falls, as mm of water an hour
  float snow;    // the share of it that is snow
  float dust;    // 0..1
  float mist;    // 0..1
};

// The climate at `n`, `heightM` above its sea: its map's, else a mild one's by its seas and latitude.
PlanetClimate weatherClimate(vec3 n, float heightM) {
  if (hasClimate > 0.5) return planetClimate(textureLod(climate, n, 0.0), heightM, season);
  float mean = 296.0 - 38.0 * n.y * n.y;
  return planetClimate(vec4(mean, 0.0, 0.0, ocean > 0.0 ? 900.0 : 40.0), heightM, season);
}

// The share of what falls in air of climate `c` that is snow: half at 1 C (Jennings et al. 2018).
float snowShare(PlanetClimate c) {
  return 1.0 - smoothstep(kMelt - 0.5, kMelt + 2.5, c.now);
}

// How often (0..1) it rains or snows with climate `c`, at the usual `rate` (mm an hour), where clouds cover `amount`.
float fallOften(PlanetClimate c, float rate, float amount) {
  return ocean > 0.0 ? min(weatherOften.x * c.rain / (rate * kFallMean * 8766.0), 0.9 * amount) : 0.0;
}

// What falls (mm an hour) where the clouds' field is `field`.
float fallRate(float field, float often, float rate) {
  float storm = smoothstep(cloudLevel(1.0 - often), cloudLevel(1.0 - 0.1 * often), field);
  return rate * (4.0 * storm * storm + storm);
}

// How fast the weather's layers turn (radians a second: `PlanetMaterials`' WEATHER_TURNS), and how the last half day is
// looked back on: how long ago (seconds) each look lies, and the hours it stands for.
const vec2 kWeatherTurns = vec2(3.5e-6, 2.0e-6);
const float kFallenAgo[3] = float[3](0.0, 14400.0, 34000.0);
const float kFallenHours[3] = float[3](2.0, 4.0, 6.0);
// How far the winds carry a storm over the time a look stands for, a little of it: as sharp as its snow lies (radians).
const float kFallenWide = 0.004;

// The snow (mm of water) the last half day's weather has left at `n`, its climate `c`: it lies where a storm has passed
// as well as under one, and none where it falls as rain.
float snowFallen(vec3 n, PlanetClimate c) {
  float share = snowShare(c);
  if (share <= 0.0) return 0.0;
  float amount = hasClimate > 0.5 ? cloudsUnder(c, clouds) : clouds;
  float rate = mix(kRainRate, kSnowRate, share);
  float often = fallOften(c, rate, amount);
  if (often <= 0.001) return 0.0;
  float fallen = 0.0;
  for (int i = 0; i < 3; ++i) {
    vec2 a = -kWeatherTurns * kFallenAgo[i], ca = cos(a), sa = sin(a);
    vec4 turn = vec4(weatherTurn.x * ca.x - weatherTurn.y * sa.x, weatherTurn.y * ca.x + weatherTurn.x * sa.x,
                     weatherTurn.z * ca.y - weatherTurn.w * sa.y, weatherTurn.w * ca.y + weatherTurn.z * sa.y);
    fallen += kFallenHours[i] * fallRate(cloudPlace(n, kFallenWide, turn).field, often, rate);
  }
  return share * fallen;
}

// The weather at `n` (`at` among the clouds), on ground `heightM` above its sea, its star at the sine `mu` of its
// elevation.
Weather weatherAt(vec3 n, CloudPlace at, float heightM, float mu) {
  Weather w;
  PlanetClimate c = weatherClimate(n, heightM);
  w.field = at.field;
  w.amount = hasClimate > 0.5 ? cloudsUnder(c, clouds) : clouds;
  w.rain = 0.0;
  w.snow = snowShare(c);
  float rate = mix(kRainRate, kSnowRate, w.snow);
  float often = fallOften(c, rate, w.amount);
  if (often > 0.001) {
    w.rain = fallRate(w.field, often, rate);
    // It falls where the clouds are closed.
    if (w.rain > 0.0) w.rain *= smoothstep(0.5, 1.0, cloudCover(at, w.amount));
  }
  float other = textureLod(surface, turned(n.zxy, weatherTurn.zw), 0.0).z;
  float dry = 1.0 - smoothstep(100.0, 400.0, c.rain);
  often = min(0.07 * weatherOften.y * dry, 0.95);
  w.dust = often > 0.001 ? smoothstep(mapLevel(1.0 - often), mapLevel(1.0 - 0.3 * often), other) : 0.0;
  often = min(0.12 * weatherOften.z * smoothstep(250.0, 900.0, c.rain) * (1.0 - smoothstep(286.0, 300.0, c.now)), 0.95);
  w.mist = often > 0.001 ? smoothstep(mapLevel(1.0 - often), mapLevel(1.0 - 0.3 * often), 0.998 - other) : 0.0;
  // Mist gathers through the night and burns off as its star climbs.
  w.mist *= weatherOften.z > 2.0 ? 1.0 : 1.0 - 0.8 * smoothstep(0.15, 0.5, mu);
  return w;
}

Weather weatherAt(vec3 n, float heightM, float mu) {
  return weatherAt(n, cloudPlace(n), heightM, mu);
}

// The clouds' base above the sea where the ground lies at `groundM`.
float cloudBase(float groundM) {
  return kCloudBaseM + 0.7 * max(groundM, 0.0);
}

// Broad noise at the place `q` in the noise volume, which gathers the clouds in groups some kilometres wide.
float cloudBroad(vec3 q) {
  return textureLod(cloudNoise, q * 0.19 + vec3(0.37, 0.11, 0.73), 0.0).x;
}

// The cover at the place `q` in the noise volume where it is `cover` on the whole: clouds stand in groups some
// kilometres wide with gaps between them (which also keeps the volume's repeats from showing).
float cloudGroups(vec3 q, float cover) {
  return saturate(cover + 10.0 * (cloudBroad(q) - 0.67) * cover * (1.0 - cover));
}

// A cloud's density (0..1) at the place `q` in the noise volume, `f` of the way up the layer, under the cover
// `cover`; its surface swollen and worn by finer billows when `fine`. `gap` is how far the broad billows fall short of
// a cloud's surface (below 0 within one).
float cloudShape(vec3 q, float f, float cover, float lod, bool fine, out float gap) {
  // Flat-based; the more there is, the taller they stand.
  float up = smoothstep(0.0, 0.1, f) * (1.0 - smoothstep(mix(0.2, 0.85, cover), mix(0.45, 1.0, cover), f));
  float billows = textureLod(cloudNoise, q, lod).x * up;
  // The billows' level that about `cover` of the sky is over.
  float edge = 1.0 - 0.62 * cover;
  // Under a closed sky the billows stand on an unbroken layer: a hollow between them shows cloud, not a hole. It
  // reaches nearly to their tops in some places, some kilometres wide, and lies low in others, so the hollows gather.
  float closed = smoothstep(0.75, 0.95, cover);
  if (closed > 0.0) {
    float high = 0.25 * smoothstep(0.55, 0.72, cloudBroad(q));
    billows = max(billows, 0.75 * closed * up * (1.0 - smoothstep(0.38 + high, 0.62 + high, f)));
  }
  gap = edge - billows;
  if (billows < edge - 0.2) return 0.0;
  if (fine) {
    billows += up * (0.45 * (textureLod(cloudNoise, q * 3.1, lod + 1.63).y - 0.5)
                     + 0.25 * (textureLod(cloudNoise, q * 9.7, lod + 3.28).y - 0.5));
  }
  return saturate((billows - edge) / 0.2);
}

float cloudShape(vec3 q, float f, float cover, float lod, bool fine) {
  float gap;
  return cloudShape(q, f, cover, lod, fine, gap);
}

// Even noise over the screen (Jimenez 2014's interleaved gradient): where a pixel's march starts in its first step.
float cloudJitter(vec2 pixel) {
  return fract(52.9829189 * fract(dot(pixel, vec2(0.06711056, 0.00583715))));
}

// The cloud's density at `at` along the ray `ro`, `rd` (planet radii, in the clouds' own frame), whose way
// through the layer (`span`) runs from the cover `ends.x` to `ends.y`; the cover there, and `cloudShape`'s gap.
float cloudAt(vec3 ro, vec3 rd, float at, vec2 span, vec2 ends, float base, float radiusM, float lod, out float cover,
              out float gap) {
  vec3 p = ro + rd * at, q = p * (radiusM / kCloudTileM);
  cover = cloudGroups(q, mix(ends.x, ends.y, saturate((at - span.x) / (span.y - span.x))));
  gap = 1.0;
  return cover > 0.0 ? cloudShape(q, (length(p) - base) * radiusM / kCloudDepthM, cover, lod, true, gap) : 0.0;
}

struct CloudView {
  vec3 light;   // what the clouds send toward the eye
  float trans;  // what they let through
  float distM;  // how far they lie, on the whole
};

// How far along a ray (`b` = dot of its start and its way, `r` the start's radius) the sphere of radius `R` lies:
// x and y its two crossings, x > y for none. (Radii of the planet; from small differences, so precise.)
vec2 shellSpan(float r, float b, float R) {
  float d = b * b - (r - R) * (r + R);
  if (d < 0.0) return vec2(1.0, -1.0);
  float s = sqrt(d);
  return vec2(-b - s, -b + s);
}

// Where the clouds over `up` take their light (planet radii): halfway up the layer, where the air thins the star's
// light less than over the ground.
vec3 cloudStand(vec3 up, float groundM, float radiusM) {
  return up * (1.0 + (cloudBase(groundM) + 0.5 * kCloudDepthM) / radiusM);
}

// The clouds from `ro` (planet radii, its centre the origin) along `rd` as far as `tMax`, over ground at
// `groundM`: `beam` the star's light at them, `skyLit` the sky's on them; `jitter` (0..1) moves the steps.
CloudView cloudsAlong(vec3 ro, vec3 rd, float tMax, float radiusM, float groundM, vec3 toStar, vec3 beam, vec3 skyLit,
                      float pixelAngle, float jitter) {
  CloudView v = CloudView(vec3(0.0), 1.0, 0.0);
  if (clouds <= 0.0) return v;
  float r = length(ro), b = dot(ro, rd);
  float base = 1.0 + cloudBase(groundM) / radiusM, top = base + kCloudDepthM / radiusM;
  vec2 inner = shellSpan(r, b, base), outer = shellSpan(r, b, top);
  if (outer.x > outer.y || outer.y <= 0.0) return v;
  bool meetsBase = inner.x <= inner.y;
  float t0, t1;
  if (r < base) {
    t0 = inner.y;
    t1 = outer.y;
  } else {
    t0 = max(outer.x, 0.0);
    t1 = meetsBase && inner.x > 0.0 ? inner.x : outer.y;
  }
  float far = kCloudFarM / radiusM;
  t1 = min(min(t1, tMax), min(far, t0 + 25000.0 / radiusM));
  if (t1 <= t0) return v;
  // Its cover at either end of the ray's way through the layer, even between them.
  vec3 at0 = normalize(ro + rd * t0), at1 = normalize(ro + rd * t1);
  float amount = hasClimate > 0.5 ? cloudsUnder(weatherClimate(at0, 0.0), clouds) : clouds;
  float cover0 = cloudCover(cloudPlace(at0), amount, t1 - t0);
  float cover1 = cloudCover(cloudPlace(at1), amount, t1 - t0);
  if (max(cover0, cover1) <= 0.0) return v;
  vec3 ro1 = turned(ro, weatherTurn.xy), rd1 = turned(rd, weatherTurn.xy), sun1 = turned(toStar, weatherTurn.xy);
  float tiles = radiusM / kCloudTileM;
  // Forward through thin cloud toward the star, even in all others.
  float u = dot(rd, toStar);
  float forward = 0.25 * phaseHG(rd, toStar, 0.7) * 12.566 + 0.75 * phaseHG(rd, toStar, -0.1) * 12.566;
  forward = clamp(forward, 0.6, 2.0);
  float seen = 0.0;
  // Clear air is crossed in steps as long as the way the billows still have to a cloud's surface, so none is missed
  // however thin; where one lands in cloud, its surface is found by halving the way back, and short steps go on from
  // there. `jitter` moves the first step alone, so no surface is grained by it.
  vec2 span = vec2(t0, t1), ends = vec2(cover0, cover1);
  float least = 80.0 / radiusM;
  float at = t0 + jitter * max(least, 0.01 * t0), last = t0;
  bool within = false;
  for (int i = 0; i < kCloudSteps; ++i) {
    if (at >= t1 || v.trans < 0.02) break;
    float stride = max(least, 0.01 * at), cover, gap;
    float lod = max(log2(max(at * pixelAngle, 0.3 * stride) * radiusM / (kCloudTileM / kCloudTexels)), 0.0);
    float d = cloudAt(ro1, rd1, at, span, ends, base, radiusM, lod, cover, gap);
    if (d <= 0.001) {
      last = at;
      at += within ? stride : clamp((gap - 0.1) * kCloudGapM / radiusM, stride, max(900.0 / radiusM, 2.0 * stride));
      within = false;
      continue;
    }
    if (!within) {
      within = true;
      float clear = last, cloudy = at;
      for (int k = 0; k < 4; ++k) {
        float mid = 0.5 * (clear + cloudy);
        if (cloudAt(ro1, rd1, mid, span, ends, base, radiusM, lod, cover, gap) > 0.001) cloudy = mid;
        else clear = mid;
      }
      at = cloudy + (0.15 + 0.2 * jitter) * stride;
      d = cloudAt(ro1, rd1, at, span, ends, base, radiusM, lod, cover, gap);
    }
    vec3 p = ro1 + rd1 * at;
    float f = (length(p) - base) * radiusM / kCloudDepthM;
    // The cloud between here and the star, from two samples toward it and the way left to the layer's top.
    vec3 near = p + sun1 * (110.0 / radiusM), away = p + sun1 * (420.0 / radiusM);
    float depth = 180.0 * cloudShape(near * tiles, (length(near) - base) * radiusM / kCloudDepthM, cover, lod + 0.5,
                                     true);
    depth += 500.0 * cloudShape(away * tiles, (length(away) - base) * radiusM / kCloudDepthM, cover, lod + 1.0, false);
    depth *= kCloudDense * cloudDepth;
    float lit = 0.5 * forward * exp(-depth) + 0.3 * exp(-0.35 * depth) + 0.17 * exp(-0.1 * depth);
    vec3 source = beam * lit + skyLit * (0.45 + 0.55 * saturate(f));
    // Low in it, what comes down through the cloud overhead: a dark belly under a thick one, bright where it is thin.
    float low = 1.0 - smoothstep(0.2, 0.45, f);
    if (low > 0.0) {
      vec3 over = p * ((base + 0.55 * kCloudDepthM / radiusM) / length(p));
      // Its depth by how far the billows overhead stand over a cloud's surface, great ones and small.
      float short0;
      cloudShape(over * tiles, 0.55, cover, lod, false, short0);
      float tall = 0.6 * (textureLod(cloudNoise, over * tiles * 3.1, lod + 1.63).y - 0.5) - short0;
      float column = kCloudDepthM * kCloudDense * cloudDepth * smoothstep(-0.1, 0.55, tall);
      vec3 down = (0.35 * max(dot(p, sun1), 0.0) * beam + 0.6 * skyLit) / (1.0 + kCloudBack * column);
      source = mix(source, beam * (lit - 0.17 * exp(-0.1 * depth)) + down, low);
    }
    float pass = exp(-kCloudDense * cloudDepth * d * stride * radiusM);
    v.light += v.trans * (1.0 - pass) * source;
    seen += v.trans * (1.0 - pass) * at;
    v.trans *= pass;
    last = at;
    at += stride;
  }
  float weight = 1.0 - v.trans;
  // The march ends short of nothing let through, which would still show a star's disc.
  v.trans = max(v.trans - 0.02, 0.0) / 0.98;
  v.distM = weight > 1e-4 ? seen / weight * radiusM : 0.0;
  // They end where their base meets the horizon.
  float shown = 1.0 - smoothstep(0.55, 1.0, t0 / far);
  v.light *= shown;
  v.trans = mix(1.0, v.trans, shown);
  return v;
}

// How much of the star's light the clouds over `n` let through to the ground there, `mu` the sine of its elevation.
float cloudShade(vec3 n, vec3 toStar, float mu, float radiusM, float groundM, float amount) {
  float base = cloudBase(groundM);
  float lift = (base + 0.35 * kCloudDepthM - groundM) / max(mu, 0.12) / radiusM;
  vec3 at = n + toStar * lift;
  vec3 dir = normalize(at);
  float cover = cloudCover(cloudPlace(dir), amount);
  if (cover <= 0.0) return 1.0;
  vec3 q = turned(dir * (1.0 + (base + 0.35 * kCloudDepthM) / radiusM), weatherTurn.xy);
  q *= radiusM / kCloudTileM;
  float d = cloudShape(q, 0.35, cloudGroups(q, cover), 2.0, false);
  return mix(1.0, 0.12, 1.0 - exp(-5.0 * cloudDepth * d));
}

// The sky's light under cloud: thick cloud passes on about a third of all that falls on it, white and from all over.
vec3 cloudedSky(vec3 skyLit, vec3 beamLevel, float cover) {
  float all = dot(skyLit + beamLevel, vec3(0.2126, 0.7152, 0.0722));
  return mix(skyLit, vec3(0.38 * all) + 0.15 * skyLit, 0.85 * cover);
}

// What `mist` over level ground does to the star's light there, its star at the sine `mu` of its elevation: x the
// share that still comes straight from the star, y the share that comes from all round instead, out of the mist that
// scattered it, in shadow as well. (The rest goes back up.) A low star's light has a long way through it.
vec2 mistLight(float mist, float mu) {
  float met = 1.0 - exp(-kMistPerM * kMistDeepM * mist / max(mu, 0.05));
  return vec2(1.0 - 0.65 * met, 0.55 * met);
}

// The cover over `n`.
float cloudsOverhead(vec3 n) {
  if (clouds <= 0.0) return 0.0;
  float amount = hasClimate > 0.5 ? cloudsUnder(weatherClimate(n, 0.0), clouds) : clouds;
  return cloudHides() * cloudCover(cloudPlace(n), amount);
}

// What the clouds over a point do to its light: x how much of its star's they let through, y the cover over it.
vec2 cloudsOver(vec3 n, vec3 toStar, float mu, float radiusM, float groundM) {
  if (clouds <= 0.0) return vec2(1.0, 0.0);
  float amount = hasClimate > 0.5 ? cloudsUnder(weatherClimate(n, 0.0), clouds) : clouds;
  return vec2(cloudShade(n, toStar, mu, radiusM, groundM, amount), cloudHides() * cloudCover(cloudPlace(n), amount));
}

// The sky's light at the sine `mu` of its star's elevation, `star` the star's light over the air and `beamT` what the
// air leaves of it on the way here. What lights the sky overhead has come through less of the air: at dusk it is
// brighter and bluer than what is left of the star's own light.
vec3 weatherSky(vec3 star, vec3 beamT, float mu) {
  vec3 tint = sky / max(max(sky.x, max(sky.y, sky.z)), 1e-3) * vec3(0.35, 0.6, 1.0);
  return star * sqrt(beamT) * tint * (0.16 * min(air, 1.0) * smoothstep(-0.12, 0.25, mu));
}

// The light on the air round the eye at `eyeP` (planet radii, planet frame), for its weather's haze: `beam` the
// star's under the clouds there, `skyLit` the sky's. `star` is the star's light over the air, `beamT` what the air
// leaves of it at the eye. The ground and the sky take the haze before them from the same, so they meet evenly.
void hazeLights(vec3 eyeP, vec3 toStar, vec3 star, vec3 beamT, out vec3 beam, out vec3 skyLit) {
  vec3 up = normalize(eyeP);
  float mu = dot(up, toStar);
  float over = cloudsOverhead(up);
  beam = star * beamT;
  skyLit = cloudedSky(weatherSky(star, beamT, mu), beam * max(mu, 0.0), over);
  beam *= 1.0 - 0.8 * over;
}

// The weather's hazes per metre on the ground: x rain or snow, y dust, z mist.
vec3 hazePerM(Weather w) {
  // Rain's extinction by its rate (0.12 R^0.81 a kilometre); snow's, for the same water, several times it.
  float rain = w.rain > 0.0 ? 1.2e-4 * pow(w.rain, 0.81) * mix(1.0, 7.0, w.snow) : 0.0;
  return vec3(rain, 3.5e-3 * w.dust, kMistPerM * w.mist);
}

// The heights they thin over (metres).
const vec3 kHazeDeepM = vec3(1800.0, 900.0, kMistDeepM);

// The height (metres) of the ground a haze lies on at a place `distM` off whose broad ground lies `groundM` high: near
// the eye the ground under it, so a valley's mist leaves its hills clear; far off the land's own there, so high land
// has its mist too.
float hazeGroundM(float groundM, float distM) {
  return mix(eyeGroundM, groundM, smoothstep(5e3, 4e4, distM));
}

// The height over sea level (metres) of a place `distM` off along a ray that climbs `rise` a metre at the eye, `eyeM`
// high itself on a planet `radiusM` in radius: the planet curves away under it.
float heightAlongM(float eyeM, float rise, float distM, float radiusM) {
  float r = radiusM + eyeM;
  float q = distM * (2.0 * r * rise + distM);
  return eyeM + q / (sqrt(max(r * r + q, 0.0)) + r);
}

// The hazes' depths over the `distM` to a place `endM` over its haze's ground, the eye `aboveM` over its own: from
// their densities at either end, the weather turning evenly from the eye's, `here`, to the place's, `there`. A place
// below that ground is taken a few of a haze's heights under it at most.
vec3 hazeTo(Weather here, Weather there, float aboveM, float endM, float distM) {
  vec3 from = aboveM / kHazeDeepM;
  vec3 climb = max(endM / kHazeDeepM, vec3(-4.0)) - from;
  climb = max(abs(climb), vec3(1e-2)) * (2.0 * step(vec3(0.0), climb) - 1.0);
  vec3 end = exp(-(from + climb));
  vec3 mean = (exp(-from) - end) / climb;     // the density's over the way
  vec3 late = (mean - end) / climb;           // and by how far along it lies
  return distM * max(hazePerM(here) * (mean - late) + hazePerM(there) * late, vec3(0.0));
}

// The hazes' depths from `aboveM` over their ground out of the air, along a ray that climbs `rise` (0 or more) a metre:
// level with the ground the planet's curve ends them.
vec3 hazeOut(vec3 perM, float aboveM, float rise, float radiusM) {
  return perM * exp(-max(aboveM / kHazeDeepM, vec3(-4.0))) * 2.0 * kHazeDeepM
       / (rise + sqrt(rise * rise + 8.0 * kHazeDeepM / (PI * radiusM)));
}

// The same for any ray into the sky, the eye's weather `here`: one that sinks (`rise` below 0) comes nearest the ground
// `distM` off, `lowM` over the haze's ground there, under the weather `there`, and climbs out again.
vec3 hazeSky(Weather here, Weather there, float aboveM, float rise, float lowM, float distM, float radiusM) {
  if (rise >= 0.0) return hazeOut(hazePerM(here), aboveM, rise, radiusM);
  return hazeTo(here, there, aboveM, lowM, distM) + hazeOut(hazePerM(there), lowM, 0.0, radiusM);
}

// What hazes of the depths `depth` (`hazeTo`, `hazeSky`) put before what lies behind them: rgb the light they scatter
// toward the eye, w what they let through. `beam` and `skyLit` the star's and the sky's light there, `dust` the
// ground's dust's colour, `u` the cosine from the star.
vec4 weatherHaze(vec3 depth, vec3 beam, vec3 skyLit, vec3 dust, float u) {
  float a = depth.x, b = depth.y, c = depth.z;
  float all = a + b + c;
  if (all <= 1e-5) return vec4(0.0, 0.0, 0.0, 1.0);
  float forward = 1.0 + 2.0 * pow(saturate(u), 8.0);
  // Under its own cloud, rain is lit by the sky alone.
  vec3 white = 0.35 * beam * forward + 0.9 * skyLit;
  vec3 grey = 0.1 * beam + 0.9 * skyLit;
  // Mist's droplets send most light nearly straight on (it glows toward a low star), and pass the rest round among
  // themselves.
  float ahead = 0.51 / pow(1.49 - 1.4 * clamp(u, -1.0, 1.0), 1.5);
  ahead /= sqrt(1.0 + ahead * ahead / 36.0);   // levels off toward the star, without an edge
  vec3 pale = (0.22 + 0.16 * ahead) * beam + 1.5 * skyLit;
  vec3 light = (a * grey + b * white * dust * 1.6 + c * pale) / all;
  float trans = exp(-all);
  return vec4(light * (1.0 - trans), trans);
}

// How high the eye stands over the ground (metres), `eyeP` its place (planet radii, planet frame) on a planet
// `radiusM` in radius: what all its weather's haze is measured from, the ground's, the sky's and the grass's alike.
float eyeAboveM(vec3 eyeP, float radiusM) {
  return max((length(eyeP) - 1.0) * radiusM - eyeGroundM, 0.0);
}

// The light `color` of a thing on the ground (a rock, a blade of grass) through the haze of the weather `w` before
// it: it lies `distM` off along `rd` (planet frame), near the eye; the rest as in `eyeAboveM`, `hazeLights` and
// `weatherHaze`.
vec3 throughHaze(vec3 color, Weather w, vec3 rd, float distM, vec3 eyeP, float radiusM, vec3 toStar, vec3 star,
                 vec3 beamT, vec3 dust) {
  if (w.rain + w.dust + w.mist <= 0.0) return color;
  vec3 beam, skyLit;
  hazeLights(eyeP, toStar, star, beamT, beam, skyLit);
  float eyeM = (length(eyeP) - 1.0) * radiusM;
  float endM = heightAlongM(eyeM, dot(rd, normalize(eyeP)), distM, radiusM) - eyeGroundM;
  vec4 before = weatherHaze(hazeTo(w, w, eyeAboveM(eyeP, radiusM), endM, distM), beam, skyLit, dust, dot(rd, toStar));
  return before.rgb + color * before.a;
}

#endif
