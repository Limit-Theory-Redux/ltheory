/* -- A planet's or moon's surface ---------------------------------------------------
   The body of material/planet (the far body) and material/planet_terrain (its terrain's patches): a
   material includes `fragment` first, then defines `planetSunShadow(p, N, L)` (how much of the star's light
   reaches the camera-relative point `p`, of normal `N`, past what stands in its way), then this. With
   `PLANET_TILE_SLOPE` defined it has included terrain_slope as well, and the mesh's normal is found by the pixel. With
   `PLANET_ROCK_SHADE` defined it has included terrain_rock_shade as well, and the ground lies in its rocks' shade.
   With `PLANET_GROUND_MARKS` defined its ground bears the marks of its kind of world (include/ground_marks).
   With `PLANET_TREES` defined it has included terrain_tree_shade: trees stand near the eye, and shade the ground.
   With `PLANET_FROM_AFAR` defined the eye is over `kFarShade`'s height and every pixel wider than `kGroundNear` shows
   the ground's own detail to: what only shows nearer is left out.
----------------------------------------------------------------------------- */

#include deferred
#include math
#include color
#include gamma
#include noise
#include blackbody
#include lava_afar
#include lava_crust
#include planet_detail
#include ice_lines
#include planet_height
#include planet_climate
#include climate_place
#include planet_ground
#ifdef PLANET_GROUND_MARKS
#include ground_marks
#endif
#include planet_canopy
#include scattering2
#include draw_block
#include planet_ring
#include space_fog

// Per-draw values of the group-2 draw block (see MaterialDefs.lua).
#define origin (mWorld[3].xyz)    // camera-relative position of the planet
#define rPlanet (drawScale.x)     // the body's scale
#define rAtmo (rPlanet * airTopSeen(atmoScale, length(eye - origin) / rPlanet)) // follows the body's scale
#define time (drawUser[0].x)      // cloud motion time
// A terrain patch (vertex/terrain) rather than the far body's sphere: its mesh holds the relief down to its
// vertices' spacing (drawUser[2].y, radians), at drawUser[5].x planet radii per unit of height.
#ifdef PLANET_SEEN
#define terrainMesh true
#else
#define terrainMesh (drawUser[2].x > 0.5)
#endif
#define terrainSpacing (drawUser[2].y)
#define terrainRelief (drawUser[5].x)
#define terrainCentre (drawUser[4].xyz)   // the patch's centre on the sphere (`PlanetPoint`'s high part)
#define terrainCentreLo (drawUser[6].xyz) // and the rest
#define terrainRadiusM (drawUser[5].y)    // the planet's radius in metres (the ground's real sizes)

#include planet_material
#ifdef PLANET_RIVERS
#include planet_channels
#endif
#include planet_weather
#include city_lights
#include planet_shade

#ifdef PLANET_FROM_AFAR
const bool kFromAfar = true;
#else
const bool kFromAfar = false;
#endif

const vec3 kIce = vec3(0.78, 0.8, 0.84);
// Ice afloat with no snow on it: clear, dark over the water beneath, and white with the bubbles frozen into it.
const vec3 kClearIce = vec3(0.08, 0.12, 0.15);
const vec3 kBubblyIce = vec3(0.32, 0.37, 0.41);
// The sea's ice with no snow on it: white with brine and air, a little blue (albedo 0.5 to 0.7).
const vec3 kSeaIce = vec3(0.52, 0.59, 0.64);

// How bright a settlement's centre is at night (the bloom and the tone map carry a metropolis's core).
const float kCityGlow = 1.4;

// How bright the hottest lava glows over the crust lit by the full star (the bloom carries it).
const float kLavaGlow = 8.0;
const float kLavaEdge = 950.0;   // the lava's temperature at its edge (K)

// How far `x` moves over a pixel of the screen (the including material's own, where it draws fewer than those).
#ifndef pixelWidth
#define pixelWidth(x) fwidth(x)
#endif

// The size of the forms whose slopes orbit overstates (radians): the ranges, basins and great craters.
const float kBroadForm = 0.006;
// How steep such forms are at the terrain's own relief (rise over run) in flat country, and in mountains, whose finer
// relief is overstated with them.
const vec2 kBroadSteep = vec2(0.01, 0.045);
// Between which heights of the eye (metres) the ground takes on the shades it has from orbit.
const vec2 kFarShade = vec2(3e4, 4e5);
// Between which widths of a pixel over the ground (metres) what it is made of gives way to its far body's palette.
const vec2 kGroundNear = vec2(20.0, 300.0);
// How much of the plains' finer relief turns the light from high up (0..1).
const float kPlainRelief = 0.3;

// A step from 0 to 1 across `edge`, linear over `aa` either side (any width, even wider than the step).
float aaStep(float edge, float aa, float x) {
  return saturate((x - edge) / max(2.0 * aa, 1e-6) + 0.5);
}

// A pixel's footprint over the terrain's mesh (radians over the planet) where it faces `nWorld`: its size at its
// distance, the mean (geometric) of its width and its length stretched by a slanting view, so detail fades on
// the ground as the mesh's own does with distance. Smooth across the mesh's triangles, where a derivative of
// the place jumps along their edges (and the detail it fades would show them).
float groundFootprint(vec3 nWorld) {
  float pixelAngle = 2.0 / (mProj[1][1] * ubo_viewport.w);
  return length(pos - eye) * pixelAngle / sqrt(max(abs(dot(normalize(pos - eye), nWorld)), 0.01)) / rPlanet;
}

// Sea water's attenuation of light (per metre, by colour): reds go first, blues last (clear coastal water).
const vec3 kWaterAbsorb = vec3(0.45, 0.07, 0.04);
// A unit of height in metres on an Earth-sized world at relief 1 (PlanetHeight's relief, the terrain's share
// of it): the far body's depths, where it has no size in metres of its own.
const float kFarMetresPerHeight = 0.012 * 0.25 * 6.371e6;

// How the wind has laid snow `deep` metres deep at `pp` (its direction `n`), seen at the footprint `foot` (radians): x
// how much deeper it lies than that (a share of it), yzw the slope of its drifts, its crust and its ripples, some
// 15 cm apart where the wind lays them (Filhol & Sturm 2015).
vec4 snowDrifts(PlanetPoint pp, vec3 n, float foot, float deep) {
  uint salt = uint(seed * 65535.0) + 1300u;
  vec4 wide = groundNoise(pp, 60.0, terrainRadiusM, foot, salt);
  vec4 small = groundNoise(pp, 7.0, terrainRadiusM, foot, salt + 1u);
  vec4 crust = groundNoise(pp, 0.6, terrainRadiusM, foot, salt + 2u);
  vec4 ripples = groundNoise(pp, 0.15, terrainRadiusM, foot, salt + 3u);
  vec3 slope = (deep * (0.45 * wide.yzw + 0.3 * small.yzw) + min(0.025, 0.1 * deep) * crust.yzw
                + min(0.004, 0.02 * deep) * smoothstep(-0.2, 0.3, small.x) * ripples.yzw) / terrainRadiusM;
  return vec4(0.45 * wide.x + 0.3 * small.x, slope - n * dot(slope, n));
}

// A lake's ice at `p` (unit), seen at the footprint `foot` (radians), `snowed` (0..1) of it under snow, as Lake
// Baikal's looks from orbit: clear ice beside bubbly, crossed by the pale ridges of refrozen cracks, the snow in drifts
// strung out along the parallels, as the prevailing winds blow. By a shore (`shoal`, 0..1) it is white, frozen to the
// bottom, and holds more of the snow. `bareIce` the share of it no snow hides.
vec3 floatingIce(vec3 p, float foot, float snowed, float shoal, out float bareIce) {
  vec3 w = p + 0.0022 * gradNoiseDAt(floor(p * 30.0), fract(p * 30.0), 5300u).yzw;
  float bubbly = 0.3 * gradNoise(w * 14.0, 5306u) + 0.6 * shoal;
  float drift = 0.25 * shoal;
  vec3 along = w * vec3(1.0, 3.0, 1.0);
  float freq = 60.0, high = 0.8;
  for (int i = 0; i < 5; ++i) {
    float fade = detailFade(foot, 1.5 * freq);
    if (fade <= 0.0) break;
    drift += fade * high * gradNoise(along * freq, 5301u + uint(i));
    if (i < 3) bubbly += fade * 0.6 * high * gradNoise(w * (0.7 * freq) + 17.0, 5307u + uint(i));
    freq *= 3.5;
    high *= 0.7;
  }
  vec3 bare = mix(kClearIce, kBubblyIce, smoothstep(-0.5, 0.5, bubbly));
  float wide = 1.4e-5, ridge = 0.0;  // a crack's half width: ~100 m on an Earth, the finer ones less
  // They run jagged, by noise finer than they are long, and are wide in some places and hair-thin in others.
  w += 3e-4 * gradNoiseDAt(floor(p * 700.0), fract(p * 700.0), 5315u).yzw
     + 5e-5 * detailFade(foot, 6000.0) * gradNoiseDAt(floor(p * 5000.0), fract(p * 5000.0), 5316u).yzw;
  float open = 0.65 + 0.9 * gradNoise(p * 1900.0, 5317u);
  freq = 45.0;
  for (int i = 0; i < 3; ++i) {
    float share = min(1.0, 2.0 * wide / foot);
    if (share < 0.02) break;
    vec4 n = gradNoiseDAt(floor(w * freq), fract(w * freq), 5310u + uint(i));
    float off = abs(n.x) / (freq * max(length(n.yzw), 0.4));
    ridge = max(ridge, share * saturate((wide * open - off) / foot + 0.5)
                       * smoothstep(-0.2, 0.2, gradNoise(p * (0.6 * freq), 5320u + uint(i))));
    freq *= 5.0;
    wide *= 0.4;
  }
  bare = mix(bare, vec3(0.55), 0.8 * ridge);
  // (No drifts where no snow lies.)
  bareIce = 1.0 - smoothstep(-0.2, 0.25, drift * min(1.0, 5.0 * snowed) + 2.0 * snowed - 0.6);
  return mix(kIce, bare, bareIce);
}

// The share of the sea at `p` (unit) under ice where it covers `amount` of it all round, seen at the footprint `foot`
// (radians): plates tens of kilometres wide, floes and brash in their gaps, open water in the leads between them, which
// close up as it freezes. `tone` (about -3..1) tells one floe's ice from the next's, older or younger, and is lowest
// along the plates' own cracks, where thin grey ice has closed old leads.
const float kPlatePixels = 12.0;  // a plate a few times as wide as this many pixels is drawn, a smaller one is not
float packIce(vec3 p, float foot, float amount, out float tone) {
  tone = 0.0;
  if (amount <= 0.0) return 0.0;
  float open = 1.0;  // the share left open
  float freq = 160.0;
  for (int i = 0; i < 3; ++i) {
    float fade = detailFade(foot, kPlatePixels * freq);
    // Of a lead less is under ice than of the sea round it.
    float share = i == 0 ? amount : 0.55 * amount;
    float lead = 0.01 + 0.12 * (1.0 - amount);  // half its width, in plates
    float mean = share * (1.0 - 3.0 * lead);
    if (fade <= 0.0) { open *= 1.0 - mean; break; }
    // Their edges are ragged, by noise finer than they are.
    vec3 q = p * freq;
    q += 0.22 * gradNoiseDAt(floor(q * 2.5), fract(q * 2.5), 5420u + uint(i)).yzw / 2.5;
    vec3 cell = floor(q), place = q - cell;
    float near = 9.0, next = 9.0, kept = 0.0, own = 0.0;
    for (int k = 0; k < 27; ++k) {
      vec3 o = vec3(float(k % 3), float((k / 3) % 3), float(k / 9)) - 1.0;
      vec3 h = cellHash(cell + o, 5400u + uint(i));
      float d = length(place - o - h);
      if (d < near) { next = near; near = d; kept = h.x * 0.7 + h.y * 0.3; own = h.z; }
      else next = min(next, d);
    }
    float inside = saturate((0.5 * (next - near) - lead) / max(foot * freq, 1e-3) + 0.5);
    // Where there is less ice a floe is smaller, down to none: it shrinks from its edge, never fades as a whole.
    float worn = 8.0 * max(0.03 - (share * 1.3 - 0.15 - kept), 0.0);
    float floe = saturate((0.5 * (next - near) - lead - worn) / max(foot * freq, 1e-3) + 0.5);
    float solid = 1.0 - open;
    tone += fade * ((2.0 * own - 1.0) * (0.6 * open + 0.35 * solid)
                    - 3.0 * solid * (1.0 - inside) * smoothstep(0.35, 0.6, kept));
    open *= 1.0 - mix(mean, floe, fade);
    freq *= 6.0;
  }
  return 1.0 - open;
}

void main() {
    vec3 L = starDir;
#ifdef PLANET_TILE_SLOPE
    // The ground's own place: a skirt's pixels (vertex/terrain) are lit as the edge they hang from, not as what lies
    // buried behind it.
    vec3 place = drawUser[3].xyz + mat3(mWorld) * vertPos;
    float altitude;  // how high the ground stands (radii)
    vec4 here;       // how hollow it is, how deep under water, the sky's share it sees (include/terrain_slope)
    vec3 N = normalize(mat3(mWorldIT) * terrainNormal(vertNormal.yz, place, altitude, here));
#else
    const vec4 here = vec4(0.0, -1.0, 1.0, 0.0);
    vec3 place = pos;
    vec3 N = normalize(normal);
#endif
    vec3 V = normalize(pos - eye);
    float NL = dot(N, L);
    // The star's direction in the planet's own frame (its surface map turns with it).
    mat3 toLocal = transpose(mat3(mWorldIT));
    vec3 Lp = normalize(toLocal * L);
    // On the terrain's mesh `vertPos` is the place relative to its patch's centre (both its parts).
    vec3 n0 = terrainMesh ? normalize(terrainCentre + terrainCentreLo + vertPos) : normalize(vertPos);
    float lat = asin(clamp(n0.y, -1.0, 1.0));

    // The map's level by this pixel's size, for every read of it: the hardware's own guess goes wrong in the pixels
    // astride two of the cube's faces, and inside branches.
    vec3 face = abs(n0);
#ifdef PLANET_SEEN
    // (By its distance and slant: beside a pixel may lie another hill, or none.)
    float across = length(pos - eye) * 2.0 / (mProj[1][1] * ubo_viewport.w) / max(abs(dot(V, N)), 0.01) / rPlanet;
#else
    float across = max(length(dFdx(n0)), length(dFdy(n0)));
#endif
    float mapAcross = across / max(face.x, max(face.y, face.z));
    float mapLod = log2(max(0.5 * float(textureSize(surface, 0).x) * mapAcross, 1.0));
    vec4 map = textureLod(surface, n0, mapLod);
    vec3 albedo;
    vec3 emission = vec3(0.0);
    vec3 Nb = N;          // the normal its terrain turns the light by
    float sea = 0.0;
    float cover = 0.0;    // cloud over it
    float shadow = 1.0;   // its clouds' and mountains' shadow
    float cloudAmount = clouds; // its cloud cover here: its climate's (`cloudiness`), else its look's
    vec3 cityLight = vec3(0.0); // its settlements' lights here
    float skyView = 0.0;  // how much of the sky the ground sees; the rest of its view is ground (terrain)
    float groundUp = 0.0; // how high its ground stands over the sea's level, as the terrain's mesh has it (radii)
    float broadShadow = 1.0; // the shadow of its clouds and ash, which lies on the ground round it as well
    vec3 water = vec3(0.0);           // the sea's colour beneath its surface
    float inland = 0.0;               // 1 over a lake or a river, 0 over the sea
    float riverM = 0.0;               // a river's depth here (metres)
    float shoal = 0.0;                // how near its bank: 1 at it, 0 over its even bed
    float bed = 0.0;                  // the share of the pixel a river's floods sweep bare
    float damp = 0.0;                 // how damp a river keeps the ground beside it, 0..1
    float iceShine = 0.0;             // how much of it is ice no snow hides, which mirrors the sky
    float playa = 0.0;                // how much of it is the salt and clay of a dried lake
    float even = 0.0;                 // how much of its finer relief lies buried under a valley's sediment
    Woods woods = kNoWoods;           // the trees and shrubs on it
    vec2 treesNear = vec2(0.0);       // the shares of them drawn as such
    PlanetPoint pp = planetPoint(n0); // the point, precisely on the terrain's mesh (below)

    if (!terrainMesh && style > 1.5) {
        // A cloud deck: broad swirls drifting with the wind, nothing beneath seen.
        float drift = time * 0.0004;
        vec4 m = texture(surface, turned(n0, drift));
        vec2 tops = deckTops(turned(n0, drift), turned(Lp, drift), 2.5, max(length(fwidth(n0)), 1e-7));
        albedo = mix(colorLow, colorHigh, smoothstep(0.32, 0.68, m.x + 0.08 * tops.x));
        albedo = mix(albedo, colorPeak, 0.6 * smoothstep(0.5, 0.75, m.y + 0.1 * tops.x));
        albedo *= tops.y;
    } else if (!terrainMesh && style > 0.5) {
        // A giant's bands, each drifting its own way along its latitude.
        float y = lat / (0.5 * PI);
        float jet = cos(y * max(1.0, bands) * 0.5 * PI);
        vec4 m = texture(surface, turned(n0, jet * time * 0.0006));
        // Its clouds' tops, drawn out along the bands, all drifting at one pace: the bands' winds would wind so fine
        // a structure up.
        float drift = time * 0.0003;
        vec2 tops = deckTops(turned(n0, drift), turned(Lp, drift), 5.0, max(length(fwidth(n0)), 1e-7));
        albedo = mix(colorLow, colorHigh, smoothstep(0.15, 0.85, m.x + 0.1 * tops.x));
        albedo = mix(albedo, colorPeak, smoothstep(0.1, 0.6, m.y));
        albedo *= mix(1.0, tops.y, 0.7);
    } else {
        // Terrain: its height above the sea (0.5), its variation, crack lines.
        float h = map.x;
        float land = saturate((h - 0.5) * 2.0);
        float depth = saturate((0.5 - h) * 2.0);

        // The terrain's slope, from the map round the point: it turns the light (the relief).
        float e = 1.5 / float(textureSize(surface, 0).x);
        vec3 up = abs(n0.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
        vec3 t1 = normalize(cross(up, n0));
        vec3 t2 = cross(n0, t1);
        float h1 = textureLod(surface, normalize(n0 + e * t1), mapLod).x;
        float h2 = textureLod(surface, normalize(n0 + e * t2), mapLod).x;
        float floorH = ocean > 0.0 ? 0.5 : 0.0;
        groundUp = (max(h, floorH) - 0.5) * 0.012 * relief * heightMult * kPlanetTerrainRelief;
        vec2 grad = vec2(max(h1, floorH) - max(h, floorH), max(h2, floorH) - max(h, floorH)) / e;
        float foot = terrainMesh ? groundFootprint(N) : length(fwidth(n0));
        // Its shore as wide as a pixel.
        float shoreH = max(0.35 * foot * length(vec2(h1 - h, h2 - h)) / e, 1e-6);
        sea = ocean > 0.0 ? smoothstep(-shoreH, shoreH, 0.5 - h) : 0.0;
        // The eye's height over the ground sets how far its relief is exaggerated.
        float share = planetReliefShare(max(length(origin), rPlanet) / rPlanet - 1.0);
        PlanetSurface ps = PlanetSurface(seed, ocean, craters, maria, volcanoes, dunes, lowlands,
                                         earthRadii, lava);
        // On the terrain's mesh, the point precisely: the patch's centre and the direction's offset from it,
        // from the small place alone (the centre's high part stands in for it where only small quantities
        // are multiplied by it), however fine the detail.
        if (terrainMesh) {
            vec3 c = terrainCentre;
            float lm1 = (2.0 * dot(c, vertPos) + dot(vertPos, vertPos)) / (1.0 + length(c + vertPos));
            pp = PlanetPoint(c, terrainCentreLo + (vertPos - c * lm1) / (1.0 + lm1));
            // The sea where the ground lies below its level (the sea's depth from its tile: exact, where the
            // mesh's own altitude is good to tens of centimetres on a far patch), its own coastline, a pixel wide or
            // more. Lakes alike.
            // The ground just over the water, as a dried lake's floor, is dry however wide a pixel.
            float deepM = here.y * terrainRadiusM, shoreM = 0.5 * pixelWidth(deepM);
            if (here.w > 0.0) shoreM = 0.5 * foot * here.w * terrainRadiusM;
            sea = smoothstep(0.0, 2.0 * max(shoreM, 0.05), deepM);
        }
        // A lava world's seas and lakes are molten rock, not water (below).
        if (lava > 0.0) sea = 0.0;
        float lavaRiver = 1.0;  // how far the nearest river of lava lies (radians; below 0 in it)
#ifdef PLANET_RIVERS
        if (lava > 0.0 && drained > 0.5 && terrainMesh && map.w < 1.0) {
            lavaRiver = planetRiver(pp, kFromAfar ? foot : 0.0, false, even).outside;
        }
#endif
        // Its rivers and lakes, where its map holds some: on the mesh each river itself, as wide as it runs or as
        // the share of the pixel it takes; on the far body the map's own share.
        if (drained > 0.5 && lava <= 0.0) {
            inland = step(0.5, h);
#ifdef PLANET_RIVERS
            // Where the map holds none itself, a texel or two off it may: a river bends out of the map's texels.
            if (terrainMesh && (map.w != 0.0 || textureLod(surface, n0, 2.0).w != 0.0)) {
                ChannelRiver river = planetRiver(pp, kFromAfar ? foot : 0.0, true, even);
                sea = max(sea, channelCover(river.outside, river.wide, foot));
                // Its bed's edge wanders and breaks up in bars, bare in the middle and grown over by its rim.
                float bars = 150.0 / terrainRadiusM;
                float ragged = gradNoise(n0 / bars, 88u) * detailFade(foot, 1.0 / bars)
                             + 0.5 * gradNoise(n0 * 5.0 / bars, 89u) * detailFade(foot, 5.0 / bars);
                float aside = river.beside + 0.45 * river.bed * ragged;
                bed = channelCover(aside + 0.25 * river.bed, 0.75 * river.bed, max(foot, 0.6 * river.bed));
                // The ground beside a river that runs is damp as far as its water soaks.
                float reach = min(1.5 * river.bed, 6.0 * river.wide);
                damp = reach > 0.0 ? saturate(reach / foot)
                       * (1.0 - smoothstep(0.0, 1.0, (aside + 0.3 * reach * ragged) / max(reach, foot))) : 0.0;
                // As deep as such a river's bankful flow (Andreadis et al. 2013).
                riverM = 0.27 * pow(2.0 * river.wide * terrainRadiusM / 7.2, 0.6);
                shoal = (1.0 - smoothstep(0.0, 0.45 * river.wide, -river.outside))
                      * (1.0 - smoothstep(0.1, 0.4, foot / max(river.wide, 1e-12)));
            }
#endif
            if (!terrainMesh) sea = max(sea, saturate(map.w));
            playa = terrainMesh ? smoothstep(-1.25e-6, -0.5e-6, here.y) * smoothstep(-0.02, -0.2, map.w)
                                : saturate(-map.w);
        }
        // From afar its small craters turn the light twice, as detail and as great forms (below): found once for both.
        PlanetSurface bandOf = ps;
        vec4 pits = vec4(0.0), pitsBand = vec4(0.0);
        if (kFromAfar) {
            bandOf.craters = 0.0;
            if (craters > 0.0 && h > 0.495) pits = planetSmallCraters(pp, foot, terrainSpacing, ps, true, pitsBand);
        }
        if (terrainMesh) {
            // The mesh's normal holds the relief down to its vertices; the detail finer than them (and as
            // fine as the pixel shows) turns the light, at the mesh's own relief.
            grad = vec2(0.0);
            if (h > 0.495 && foot < terrainSpacing) {
                // (As even as the mesh on a valley's floor and a dried lake: gen/terrain_patch.)
                vec3 g = planetDetailBandDAt(pp, h, foot, terrainSpacing, bandOf, false).yzw
                       + smoothstep(0.495, 0.505, h) * pitsBand.yzw;
                grad = (1.0 - max(even, playa)) * vec2(dot(g, t1), dot(g, t2));
            }
        } else {
            // Close up, where a texel of the map spans several pixels, the height function's detail
            // (include/planet_height) turns the light as well: its slope, at the pixel's footprint.
            float mapTexel = 1.6 / float(textureSize(surface, 0).x);
            float close = 1.0 - smoothstep(0.25 * mapTexel, 0.6 * mapTexel, foot);
            if (close > 0.0 && h > 0.495) {
                vec3 g = planetDetailBandD(planetPoint(n0), h, foot, 1e30, ps).yzw;
                grad += close * vec2(dot(g, t1), dot(g, t2));
            }
            // Lakes lie level, water or ice.
            grad *= 1.0 - inland * sea;
        }
        // From high up the light is turned by more than the ground's own slopes, so its great forms read from space:
        // ranges with all their finer relief, basins and craters. The hills on the plains fade instead: each size of
        // them is steeper than the last, so what a pixel just shows of them would cover a plain with one even pattern.
        float reliefK = terrainMesh ? terrainRelief : 0.012 * relief * heightMult * kPlanetTerrainRelief;
        float great = share / kPlanetTerrainRelief, finer = great;
        float aloft = smoothstep(0.01, 0.1, max(length(origin), rPlanet) / rPlanet - 1.0);
        vec3 broad = vec3(0.0);
        if (aloft > 0.0) {
            float lod = max(mapLod, log2(float(textureSize(surface, 0).x) / 256.0));
            float b0 = max(textureLod(surface, n0, lod).x, floorH);
            broad = reliefK / kBroadForm
                  * ((max(textureLod(surface, normalize(n0 + kBroadForm * t1), lod).x, floorH) - b0) * t1
                     + (max(textureLod(surface, normalize(n0 + kBroadForm * t2), lod).x, floorH) - b0) * t2);
            // (A cratered world's steps are its basins' shores and its craters' walls, not ranges.)
            float ranges = smoothstep(kBroadSteep.x, kBroadSteep.y, length(broad)) * smoothstep(0.6, 0.3, craters);
            finer = mix(mix(1.0, kPlainRelief, aloft), great, ranges);
            if (craters > 0.0 && ranges < 1.0 && h > 0.495) {
                if (!kFromAfar) pits = planetSmallCraters(pp, foot, 1e30, ps);
                broad += (1.0 - playa) * reliefK * (pits.yzw - n0 * dot(pits.yzw, n0));
            }
            broad *= great - finer;
        }
        // About the mesh's own normal: a lumpy body's shape turns the light as well.
        vec3 nLocal = normalize(toLocal * N);
        if (terrainMesh) nLocal = normalize(n0 + finer * (nLocal - n0 * dot(nLocal, n0)) - broad);
        vec3 fineSlope = finer * reliefK * (grad.x * t1 + grad.y * t2);
        if (!terrainMesh) fineSlope += broad;
        vec3 nb = normalize(nLocal - fineSlope);
        Nb = normalize(mat3(mWorldIT) * nb);
        // A plane tilted by an angle sees the sky over (1 + cos) / 2 of its view, ground over the rest; on the
        // terrain's mesh, no more than the terrain round it leaves (gen/terrain_sky): a hollow sees less.
        skyView = 0.5 + 0.5 * dot(nb, n0);
        if (terrainMesh) skyView = min(skyView, here.z);
        // The ground's steepness (rise over run / 3, as its relief is shown).
        float slope = length(fineSlope) / 3.0;
        // The slope snow lies by: the ground's large forms (on the terrain's mesh, its own normal), not the
        // bumps finer than them, so it fills bowls and shoulders whole and leaves walls bare whole.
        float snowSlope = slope;
        // Its climate here (include/planet_climate), at its ground's height and the sea's.
        float v = map.y;
        // From high up its variation goes on past its map's finest, down to the pixel; from lower down what the ground
        // is made of has shades of its own. By the eye's height over the world, so a view's far ground is that at its
        // feet, and none of it changes as the eye flies toward it.
        float shade = 0.0;
        float eyeUpM = (length(eye - origin) / rPlanet - 1.0) * terrainRadiusM;
        float shadeFar = terrainMesh && !kFromAfar ? smoothstep(kFarShade.x, kFarShade.y, eyeUpM) : 1.0;
        if (shadeFar > 0.0) shade = shadeFar * groundShade(n0, foot, uint(seed * 65535.0) + 1700u);
        v += 0.22 * shade;
        bool climateHere = hasClimate > 0.5;
        PlanetClimate cl, clSea;
        vec3 low = colorLow, high = colorHigh;
        float jitter = 0.0;      // breaks up its climate's edges (-1..1)
        float freezes = 0.0;     // how far fresh water is frozen here by its climate (0..1)
        // How much of its land plants cover here: none on a sand sea's dunes.
        float sandSea = planetSandCover(n0, h, ps);
        float plantShare = plants * (1.0 - sandSea);
        if (climateHere) {
            vec4 texel = texture(climate, climatePlace(n0));
            // (From afar its edges fray at every size, not in spots of one.)
            jitter = climateJitter(n0, v);
            jitter += shadeFar * (0.8 * shade - 0.45 * jitter);
            cl = planetClimate(texel, (h - 0.5) * climateRelief, season);
            clSea = planetClimate(texel, 0.0, season);
            freezes = freshIce(cl, jitter);
            cloudAmount = cloudsUnder(cl, clouds);
            // Plants where it is warm and wet enough (the palette's ground), elsewhere bare ground: sand and
            // dust where it is dry, the highlands' scrub and tundra where it is cold.
            if (plants > 0.0) {
                plantShare = plants * plantCover(cl, jitter) * (1.0 - sandSea);
                // Beside a river plants grow even in a desert, where its floods leave them ground.
                plantShare = max(plantShare, plants * 0.85 * damp * (1.0 - bed)
                                             * smoothstep(kMelt + 4.0, kMelt + 14.0, cl.warmest));
                float worldM = terrainMesh ? terrainRadiusM : earthRadii * 6.371e6;
                float known;
                float chance = woodsChance(pp, worldM, foot, seed, known);
                float cs = max(dot(nLocal, n0), 0.05);
                woods = woodsAt(cl, chance, known, terrainMesh ? sqrt(max(1.0 - cs * cs, 0.0)) / cs : 0.0, damp);
                float grown = plants * (1.0 - sandSea) * (1.0 - playa) * (1.0 - bed);
                woods.trees *= grown;
                woods.shrubs *= grown;
#ifdef PLANET_TREES
                if (!kFromAfar) treesNear = treesDrawn(length(pos - eye) / rPlanet * terrainRadiusM);
#endif
                vec3 bare = mix(colorHigh, dryColor, smoothstep(kMelt + 4.0, kMelt + 14.0, cl.warmest));
                float straw = max(0.8 * grassWithered(cl), grassParched(woods.water));
                low = mix(bare, mix(mix(colorLow, plantColor, 0.45), dryColor * 0.7, straw), plantShare);
                high = mix(bare * 1.05, mix(colorHigh, dryColor * 0.75, straw), plantShare);
            }
        }

        // Close up on the terrain's mesh, what its ground is made of (include/planet_ground), in place of the
        // far body's palette from tens of metres a pixel down: its colour, and its detail turning the light.
        float groundNear = 0.0;
        PlanetGround pg;
        // A lava world's ground is black crust, ash on its older flows, and none of its cliffs or stones are paler:
        // the yellow its vents breathe out lies only near them (below).
        vec3 crag = colorPeak;
        float flowAge = 0.0;
        // How much sulphur and its frost cover the crust of a world with lava, as Io's: they bury its joints and its
        // roughness but for its young flows'.
        float sulphur = 0.0;
        if (lava > 0.0) {
            sulphur = smoothstep(0.2, 0.3, dot(colorHigh, vec3(0.2126, 0.7152, 0.0722)));
            flowAge = lavaFlowAge(n0, lavaSeedOffset(seed), foot);
            high = mix(low, high, 0.1 + 0.9 * smoothstep(-0.5, 1.0, flowAge + 0.6 * (v - 0.5)));
            crag = mix(low, high, 0.7);
        }
        vec3 plainNormal = nb;  // without the detail of what the ground is made of
        if (terrainMesh) {
            float c = max(dot(nb, n0), 0.05);
            float steep = sqrt(max(1.0 - c * c, 0.0)) / c;
            slope = steep / 3.0;
            float cm = max(dot(nLocal, n0), 0.05);
            snowSlope = sqrt(max(1.0 - cm * cm, 0.0)) / cm / 3.0;
            float footM = foot * terrainRadiusM;
            if (!kFromAfar) {
                groundNear = (1.0 - smoothstep(kGroundNear.x, kGroundNear.y, footM)) * smoothstep(0.495, 0.5, h);
            }
            if (groundNear > 0.0) {
                vec3 grass = climateHere ? mix(plantColor, dryColor * 0.75,
                                               max(grassWithered(cl), grassParched(woods.water))) : plantColor;
                pg = planetGround(pp, n0, h, steep, foot, terrainRadiusM, high, crag, grass,
                                  plantShare, ice, seed);
#ifdef PLANET_GROUND_MARKS
                // What its world does to it here (include/ground_marks).
                float level = 1.0 - smoothstep(0.08, 0.3, steep);
                GroundSite site;
                site.thin = 1.0 - smoothstep(0.2, 0.5, air);
                // Sand seas, and sheets of it blown between them on a world that has them; a lake's bed holds none.
                float drift = dunes > 0.0 ? 0.8 * level * smoothstep(0.75 - 0.5 * dunes, 1.0 - 0.5 * dunes,
                                                                     0.5 + 0.5 * pg.broad.x + 0.25 * pg.broad.y) : 0.0;
                site.sand = air > 0.0 && lava <= 0.0 ? max(sandSea, max(drift, pg.layers.shore) * (1.0 - playa)) : 0.0;
                site.wind = air > 0.0 && (site.sand > 0.0 || cracks > 0.0 || lava > 0.0)
                          ? planetWind(n0, planetSeedOffset(seed)).xyz : cross(vec3(0.0, 1.0, 0.0), n0);
                site.wind = normalize(site.wind - n0 * dot(site.wind, n0) + vec3(1e-6, 0.0, 0.0));
                site.stones = pebbles;
                site.beds = beds;
                site.altM = altitude * terrainRadiusM;
                site.rise = n0 - nb / c;
                site.salt = level * smoothstep(0.5, 0.9, playa);
                site.mud = level * playa * (1.0 - smoothstep(0.5, 0.9, playa));
                float water = max(max(ocean, ice), cracks);
                site.frost = climateHere && lava <= 0.0 ? smoothstep(0.0, 0.1, water)
                           * smoothstep(kMelt - 3.0, kMelt - 9.0, cl.mean + 2.0 * jitter) : 0.0;
                site.impacts = craters * (air > 0.0 ? 0.35 * site.thin * (1.0 - sandSea) : 1.0);
                site.crust = lava > 0.0 ? 1.0 : 0.0;
                site.ice = cracks > 0.0 && air > 0.0 && ocean <= 0.0 ? smoothstep(0.02, 0.15, air) : 0.0;
                markGround(pg, site, pp, n0, steep, foot, terrainRadiusM, high, crag, seed);
#endif
                nb = normalize(nb - groundNear * pg.slope);
                Nb = normalize(mat3(mWorldIT) * nb);
            }
        }

        // Detail finer than the map on a lava world's young crust: rough ground whose bumps turn the light,
        // and its shade.
        // On the terrain's mesh its slope is the noise's own: a pixel there is far finer than `n0` holds, and its
        // neighbours' differences would be that rounding's.
        vec2 rock = vec2(0.0);
        vec3 bumpSlope = vec3(0.0);
        if (lava > 0.0) {
            if (terrainMesh) {
                float shade;
                vec4 d = rockDetailD(pp, 160.0, foot, 11u, shade);
                rock = vec2(d.x, shade);
                bumpSlope = d.yzw;
            } else {
                rock = rockDetail(n0, 160.0, foot, 11u);
            }
        }
        // (From afar its slopes' fine bumps run together into a softer relief.)
        float bumpShare = relief * mix(1.0, 0.35, smoothstep(3e-5, 4e-4, foot)) * (1.0 - 0.75 * sulphur * aloft);

        // The ground: lowlands to highlands to peaks, bare rock on steep slopes, its variation.
        // Lowlands to highlands, then bare rock from the tree line to the snow line (include/planet_ground).
        float snowLand = (groundSnowLine(n0.y, ice) - 0.5) * 2.0;
        vec3 ground = mix(low, high, smoothstep(0.0, 0.45, land + 0.35 * (v - 0.5)));
        ground = mix(ground, crag, smoothstep(snowLand - 0.14, snowLand - 0.02, land + 0.08 * (v - 0.5)));
        ground = mix(ground, crag * 0.85, smoothstep(0.25, 0.6, slope));
        ground *= (0.82 + 0.36 * v) * (1.0 + 0.22 * rock.y) * (1.0 + 0.1 * shade);
        if (groundNear > 0.0) ground = mix(ground, pg.albedo, groundNear);
        if (terrainMesh) {
            // Hollows darker (damper; their sides' shade is the sky they hide), crests a little paler; the
            // ground just above water wet and dark, unless it is frozen.
            float hollow = clamp(here.x * 6.0, -1.0, 1.0);
            ground *= 1.0 - 0.12 * max(hollow, 0.0) + 0.08 * max(-hollow, 0.0);
            ground *= mix(mix(0.55, 1.0, freezes), 1.0, smoothstep(0.1, 1.4, -here.y * terrainRadiusM));
        }
        // Flows of their own ages across a lava world's crust: lobes darker or paler than those round them.
        if (lava > 0.0) ground *= exp(0.5 * flowAge);
        // On sulphur the young ones lie dark, and pale frost gathers over the old ground between them, in fields from a
        // continent's size down to the pixel's.
        vec3 laid = vec3(1.0);  // how far those shade it
        if (sulphur > 0.0) {
            vec3 bare = ground;
            vec3 q = n0 * 4.3 + planetSeedOffset(seed);
            float field = gradNoise(q, 5160u) + 0.5 * gradNoise(q * 2.7 + 0.4 * flowAge, 5161u) + 0.35 * shade;
            // Most of the young flows lie together, in the countries that pour them out.
            float pours = smoothstep(-0.05, 0.3, gradNoise(q * 0.6 + 31.7, 5162u));
            ground = mix(ground, colorPeak * (1.0 + 0.1 * shade),
                         0.6 * sulphur * smoothstep(0.0, 0.6, field) * smoothstep(-0.3, 0.1, flowAge));
            ground = mix(ground, colorLow * vec3(0.55, 0.5, 0.6),
                         sulphur * mix(0.12, 0.7, pours) * smoothstep(0.2, 0.5, -flowAge - 0.3 * field + 0.15 * shade));
            laid = ground / max(bare, vec3(1e-3));
        }
        // The lines across an icy crust: ridges, darker, reddish ground along them.
        if (cracks > 0.0 && lava <= 0.0) {
            IceLines lines = iceLines(n0, foot, uint(seed * 65535.0) + 2900u);
            ground = mix(ground, colorLow * vec3(0.55, 0.42, 0.32), cracks * lines.dark);
            ground = mix(ground, colorHigh, 0.6 * cracks * lines.pale);
            nb = normalize(nb - cracks * (1.0 - groundNear) * lines.rise);
            Nb = normalize(mat3(mWorldIT) * nb);
        }
        // Ray streaks: fresh, bright ejecta over everything round young craters.
        if (rays > 0.0) ground = mix(ground, colorPeak * 1.8, saturate(rays * map.z * 1.5));

        // The sea: deeper, darker (light absorbed on its way down and up), paler over the shelves. On the
        // terrain's mesh at its depth in metres (from the sea floor the terrain keeps): the deep water's own
        // colour, and through shallow water its sandy floor's, dimmed along the light's way down and back up,
        // reds first: turquoise over a few metres, blue past tens.
        // From afar the same, its depth in metres as the relief gives it on an Earth-sized world: turquoise
        // only over the shallowest shelves, the open sea dark.
        float depthM = terrainMesh ? here.y * terrainRadiusM : depth * 0.5 * kFarMetresPerHeight * relief;
        vec3 sand = mix(colorHigh, vec3(0.62, 0.56, 0.44), 0.6);
        if (inland > 0.0) depthM = terrainMesh ? max(depthM, riverM) : 40.0;
        water = oceanColor + (sand - oceanColor) * exp(-2.0 * kWaterAbsorb * max(depthM, 0.0));
        // A river carries what its country gives it: tan silt from bare ground, little from under plants, where it runs
        // green; its floor shows through only along its banks.
        if (riverM > 0.0) {
            vec3 run = mix(vec3(0.1, 0.095, 0.06), vec3(0.02, 0.085, 0.07), saturate(1.3 * plantShare));
            run = mix(run, mix(run, sand, 0.55) * vec3(0.85, 1.0, 0.95), shoal);
            water = mix(run, water, smoothstep(0.0, 2.0, here.y * terrainRadiusM / riverM - 1.0));
        }
        // The beds its floods sweep are sand and gravel; what dried lakes leave is pale clay and salt.
        ground *= 1.0 - 0.3 * damp * (1.0 - freezes);
        ground = mix(ground, sand * (0.65 + 0.3 * v), 0.6 * bed);
        vec3 lakeBed = mix(sand, vec3(0.62, 0.6, 0.55), smoothstep(0.35, 0.65, v)) * mix(1.0, pg.tone, groundNear);
        ground = mix(ground, lakeBed, 0.85 * playa);
        if (woods.trees > 0.0) {
            float worldM = terrainMesh ? terrainRadiusM : earthRadii * 6.371e6;
            ground = woodsFloor(ground, woods, pp, foot, worldM, plantColor);
        }
        // The snow lying here, by its climate on a world with seas (snow needs their water), and what its weather has
        // let fall in the last hours; without one its polar caps, reaching further over high ground, and snow above
        // the snow line, lower toward the poles, where it has water to fall (a dry world's ice is its polar caps
        // alone). Ice where its sea freezes, and on every world where its lakes and rivers do.
        SnowPack pack = kNoSnow;
        float frozen = 0.0, freshMm = 0.0;
        if (lava > 0.0) {
            // None lies on ground as hot as a lava world's.
        } else if (climateHere && ocean > 0.0) {
            pack = snowPack(cl, jitter);
            frozen = seaIce(clSea, jitter);
        } else if (ice > 0.0) {
            float edge = 1.0 - ice;
            frozen = smoothstep(edge - 0.03, edge + 0.05, abs(n0.y) + 0.08 * (v - 0.5) + 0.45 * ice * land);
            float line = smoothstep(snowLand - 0.02, snowLand + 0.03, land + 0.08 * (v - 0.5))
                       * smoothstep(0.0, 0.1, ocean);
            pack = SnowPack(0.7 * max(frozen, line), 180.0);
        }
        if (climateHere && inland > 0.0) frozen = ocean > 0.0 ? freezes : max(frozen, freezes);
        if (terrainMesh && !kFromAfar && air > 0.0 && ocean > 0.0) {
            float near = cloudsStand((length(eye - origin) / rPlanet - 1.0) * terrainRadiusM);
            if (near > 0.0) {
                freshMm = near * snowFallen(n0, climateHere ? cl : weatherClimate(n0, (h - 0.5) * terrainRelief
                                                                                      * terrainRadiusM));
                pack = snowOnto(pack, freshMm);
            }
        }
        // It lies on the ground as deep as it is: over its hollows first, its stones and clods standing out of a thin
        // cover, its grass out of a deeper one; blown into drifts, and thin where the ground is steep, by its large
        // forms more than by its bumps, so it fills bowls and shoulders and streaks the walls between them.
        float snowed = 0.0;
        if (pack.depth > 0.0 && sea < 1.0) {
            float lump = 0.5 * (v - 0.5);
            vec3 drifts = vec3(0.0);
            float rough = 0.02, bump = 0.0;
            if (terrainMesh && groundNear > 0.0) {
                vec4 blown = groundNear * snowDrifts(pp, n0, foot, min(pack.depth, 0.6));
                lump += blown.x;
                drifts = blown.yzw;
                rough = mix(rough, pg.rough, groundNear);
                bump = groundNear * pg.bump;
            }
            float held = snowHeld(3.0 * mix(slope, snowSlope, 0.65));
            // Over a country it lies uneven: deep in some valleys while the next is bare, so it ends in patches.
            float uneven = shadeFar * (2.2 * shade + 2.0 * (v - 0.5) - 0.4);
            rough = mix(rough, 0.05, shadeFar);
            float lies = pack.depth * held * max(1.0 + lump, 0.1) * exp(uneven);
            snowed = snowCover(lies - 0.8 * bump, pack.dense, rough);
            // From near by its patches end in an edge a pixel or two wide: there is snow at a place or none.
            float edge = clamp(pixelWidth(snowed), 0.02, 0.2);
            snowed = mix(snowed, smoothstep(0.5 - edge, 0.5 + edge, snowed), groundNear);
            // Where it thaws, the ground between is wet.
            if (climateHere) {
                float thaw = smoothstep(kMelt - 1.0, kMelt + 2.0, cl.now);
                ground *= 1.0 - 0.35 * thaw * saturate(8.0 * pack.depth);
            }
            vec3 lain = mix(snowColor(pack.dense), kFreshSnow, saturate(0.25 * freshMm));
            // Seen from afar it is of many ages, wind-packed and dusty, and the country stands out of it in places.
            lain = mix(lain, kSnowCountry, shadeFar * saturate(0.7 - 0.45 * shade));
            snowed *= 1.0 - 0.15 * shadeFar * saturate(0.5 - shade);
            ground = mix(ground, lain, snowed);
            if (terrainMesh && groundNear > 0.0) {
                // It buries what is lower than it lies deep, and its own drifts turn the light.
                float buried = exp(-lies / 0.12);
                vec3 snowNormal = normalize(plainNormal - groundNear * buried * pg.slope - drifts);
                nb = normalize(mix(nb, snowNormal, snowed));
                Nb = normalize(mat3(mWorldIT) * nb);
            }
            bumpShare *= 1.0 - 0.6 * snowed;
        }
        // The woods on it, those not drawn as trees.
        if (woods.trees + woods.shrubs > 0.0 && sea < 1.0) {
            float cover0;
            ground = wooded(ground, woods, treesNear, pp, n0, -normalize(toLocal * V), Lp, foot,
                            terrainMesh ? terrainRadiusM : earthRadii * 6.371e6, plantColor, dryColor, pack.depth, seed,
                            cover0);
            nb = normalize(mix(nb, plainNormal, cover0));
            Nb = normalize(mat3(mWorldIT) * nb);
        }
        albedo = mix(ground, water, sea);
        if (sea * frozen > 0.0) {
            // Frozen to the bottom where a lake is shallow; from afar, round its edge. A lake freezes from there, the
            // sea in floes. Snow lies on it as on the land beside it, but for what the wind takes off a dry world's.
            float shoalIce = terrainMesh ? exp(-0.3 * max(depthM, 0.0)) : inland * (1.0 - smoothstep(0.6, 1.0, sea));
            float lying = snowCover(pack.depth, pack.dense, 0.01);
            float dusted = climateHere ? max(iceSnow(cl, jitter) * lying, snowCover(freshMm / kSnowNew, kSnowNew, 0.01))
                                       : lying;
            float iced;
            vec3 afloat;
            if (inland > 0.0) {
                float bareIce;
                iced = smoothstep(0.35, 0.65, frozen + 0.4 * (shoalIce - 0.5));
                afloat = floatingIce(n0, foot, dusted, shoalIce, bareIce);
                iceShine = sea * iced * bareIce;
                // It lies flat over its bed, and shows none of the ground's marks.
                nb = normalize(mix(nb, plainNormal, sea * iced));
                Nb = normalize(mat3(mWorldIT) * nb);
            } else {
                // The sea's: snow lies evenly on its floes; calm from afar, where they run together.
                float tone;
                iced = packIce(n0, foot, 0.985 * frozen, tone);
                afloat = mix(kSeaIce, kIce, 0.35 + 0.65 * dusted) * (1.0 + 0.1 * tone + 0.03 * jitter + 0.12 * shade);
            }
            albedo = mix(albedo, afloat, sea * iced);
            // The wind drifts what lies on it as on land, some 0.3 m of it (Warren et al. 1999).
            float iceNear = terrainMesh && !kFromAfar
                          ? 1.0 - smoothstep(kGroundNear.x, kGroundNear.y, foot * terrainRadiusM) : 0.0;
            iceNear *= sea * iced * dusted;
            if (iceNear > 0.0) {
                nb = normalize(nb - iceNear * snowDrifts(pp, n0, foot, 0.3).yzw);
                Nb = normalize(mat3(mWorldIT) * nb);
            }
            sea *= 1.0 - iced;
            bumpShare *= 1.0 - 0.6 * iced;
        }

        // Its settlements' lights, on its night side, on dry land.
        if (cities > 0.5 && NL < 0.1) {
            vec3 halo;
            int towns = int(cities + 0.5), ways = int(roads + 0.5), caps = towns + ways;
            cityLight = cityLights(n0, foot, towns, caps, halo) * (1.0 - sea);
            cityLight += roadLights(n0, foot, towns, ways, caps + (towns + kCityGroup - 1) / kCityGroup) * (1.0 - sea);
            // The light its air scatters round them: over the sea as well, more through hazier air.
            cityLight += halo * step(0.02, air) * (0.5 + haze);
        }

        // Lava: molten in the crust's fissures, lakes and seas (the map's distance to it, radians), a black body's
        // glow. A lake lies under a dark crust: it glows along a broken rim, where the crust grinds on the shore, in
        // the seams between the plates it drifts apart in, and where it has sunk. The young crust beside the lava is
        // dark, broken by cooling joints that glow where it is still hot, and lit dull red from beneath.
        float lavaRise = 0.0;  // the lava's own relief (radians), and the slope of the plates on it
        vec3 plateSlope = vec3(0.0);
        // From orbit its whole crust stands for all this at once (include/lava_afar).
        float afar = lava > 0.0 ? smoothstep(1e-4, 6e-4, foot) : 0.0;
        vec3 afarSlope = vec3(0.0);
        if (lava > 0.0) {
            float sd = map.w * 0.01;
            vec3 so = lavaSeedOffset(seed);
            // Close up, where a texel of the map spans several pixels, the field itself at the pixel near the
            // lava: cracks narrower than a texel stay sharp. Its edge follows the rock's detail. A sea's shore is
            // where the terrain's mesh meets its level.
            float texel = 1.6 / float(textureSize(surface, 0).x);
            float exact = 1.0 - smoothstep(0.25 * texel, 0.6 * texel, foot);
            // (A far body's rivers and lakes are its map's alone. A river narrower than a texel runs between their
            // middles, where the map says it lies up to half a texel off: read nearer, it does not break into dots.)
            if (!terrainMesh && drained > 0.5) {
                exact = 0.0;
                sd -= 0.3 * texel;
            }
            if (exact > 0.0 && sd < 2.0 * texel) {
                LavaPlace at = lavaPlace(pp, so, lava, seed, volcanoes);
                float f = min(min(at.flow, at.pool), lavaRiver) + 0.25 * rock.x;
                if (ocean > 0.0) f = min(f, terrainMesh ? -here.y / kLavaShoreSlope : lavaSea(h));
                sd = mix(sd, f, exact);
            }
            float aa = terrainMesh ? foot : clamp(fwidth(sd), 1e-9, 1.5 * foot);
            float molten = smoothstep(aa, -aa, sd);
            float depth = max(0.0, -sd);
            float fresh = exp(-max(sd, 0.0) / 0.02);
            // It lies level: none of the ground's own relief turns the light on it.
            Nb = normalize(mix(Nb, normalize(mat3(mWorldIT) * n0), molten));

            // The crust on the lava (include/lava_crust): its plates, the seams between them, and its rough skin.
            LavaLight light = LavaLight(molten, 1.0);
            float broken = 1.0, plates = 0.0, skinTone = 0.0;
            if (molten > 0.0 && afar < 1.0) {
                LavaCrust crust = lavaCrust(pp, so, mod(time, 65536.0), foot, abs(dot(V, N)), normalize(toLocal * V),
                                            depth);
                light = LavaLight(crust.light.share * molten, crust.light.hot);
                broken = crust.broken;
                plates = crust.plates;
                plateSlope = crust.slope;
                skinTone = crust.tone;
            }
            float open = light.share * smoothstep(0.6, 0.8, light.hot);
            float covered = molten - open;

            // Cooling joints across the crust at two scales: dark seams, glowing where the crust is young. From afar
            // they stand for all the finer ones along them; nearer they narrow with the pixel, down to fissures.
            float joints = 0.0, groove = 0.0;
            float jointFade = detailFade(foot, 260.0) * (1.0 - afar);
            if (jointFade > 0.0) {
                float width = clamp(1.2 * foot * 260.0, 0.0015, 0.04);
                groove = width / 0.04;
                // None runs straight: each wanders by the ground's own lumps.
                vec3 q = n0 * 260.0 + 0.16 * vec3(gradNoise(n0 * 900.0, 74u), gradNoise(n0 * 900.0, 75u),
                                                  gradNoise(n0 * 900.0, 76u));
                float line = 1.0 - aaStep(width, foot * 260.0, cellBorder(q, 71u).x);
                float fineFade = detailFade(foot, 700.0);
                if (fineFade > 0.0) {
                    float fine = cellBorder(q * 2.69, 72u).x;
                    line = max(line, 0.8 * fineFade * (1.0 - aaStep(clamp(1.2 * foot * 700.0, 0.0015, 0.035),
                                                              foot * 700.0, fine)));
                }
                joints = jointFade * line * (1.0 - molten);
                // (Under sulphur they show on the young crust alone.)
                joints *= mix(1.0, max(smoothstep(0.15, 0.6, fresh), 0.7 * smoothstep(0.35, 0.5, -flowAge)), sulphur);
            }
            float jointGlow = joints * fresh * smoothstep(-0.3, 0.6, gradNoise(n0 * 90.0, 73u));
            // Heat through thin crust, mottled; even from afar.
            float mottle = mix(0.45, 0.5 + 0.5 * gradNoise(n0 * 110.0, 81u), detailFade(foot, 110.0));
            float under = fresh * fresh * smoothstep(0.3, 0.8, mottle) * (1.0 - molten)
                        + covered * smoothstep(-0.2, 0.7, gradNoise(n0 * 24.0 + so, 5168u));
            float cooling = exp(-max(sd, 0.0) / 0.0022) * (1.0 - molten) + 0.03 * covered;
            // From near by that heat shows in winding cracks and thin patches: the crust's skin goes dark within
            // minutes. Close up only the cracks are left of it, a hand's to a step's width of them.
            float thin = detailFade(foot, 2e4);
            if (thin > 0.0 && cooling + under > 1e-3) {
                float patches = gradNoise(n0 * 2e4, 77u);
                float bend = detailFade(foot, 8e4) * gradNoise(n0 * 8e4, 78u);
                float fine = detailFade(foot, 3.2e5) * gradNoise(n0 * 3.2e5, 79u);
                float line = 1.0 - smoothstep(0.0, 0.09, abs(bend + 0.3 * fine));
                float glows = 0.06 + smoothstep(-0.25, 0.35, patches) * (0.2 + 0.5 * fine + 1.1 * line);
                float close = detailFade(foot, 1048576.0);
                if (close > 0.0) {
                    vec3 cell, place;
                    planetLattice(pp, 1048576.0, so, cell, place);
                    float frayed = fine + 0.3 * gradNoiseDAt(cell, place, 80u).x;
                    float great = 1.0 - smoothstep(0.0, max(0.006, 1.2 * foot * 8e4), abs(bend + 0.3 * frayed));
                    float small = 1.0 - smoothstep(0.0, max(0.015, 1.2 * foot * 3.2e5), abs(frayed));
                    glows = mix(glows, 0.01 + smoothstep(-0.25, 0.35, patches) * (2.4 * great + 1.4 * small), close);
                }
                float seen = mix(1.0, glows, thin);
                cooling *= max(seen, 0.0);
                under *= max(seen, 0.0);
            }
            // The molten lava churns.
            float churn = 1.0 + 0.12 * detailFade(foot, 400.0) * gradNoise(n0 * 400.0 + vec3(time * 0.004), 91u);

            float hottest = max(lavaHeat, kLavaEdge);
            float dull = 0.75 * kLavaEdge, warm = 0.85 * kLavaEdge;
            emission = kLavaGlow * (pow(hottest / kLavaBright, 4.0) * blackbody(hottest * light.hot)
                                    * lavaBrightness(light) * churn
                                    + 0.5 * blackbody(1.6 * dull) * pow(dull / kLavaBright, 4.0) * cooling
                                    + 0.6 * blackbody(1.6 * warm) * pow(warm / kLavaBright, 4.0)
                                    * (0.6 * jointGlow + 0.25 * under));
            // What the vents breathe out settles in patches a way off them, past the young crust at their edge.
            float fall = exp(-max(sd, 0.0) / 0.028) * smoothstep(0.0005, 0.006, sd)
                       * smoothstep(0.1, 0.6, gradNoise(n0 * 9.0 + so, 5150u)
                                              + 0.8 * detailFade(foot, 700.0) * gradNoise(n0 * 700.0, 82u));
            albedo = mix(albedo, colorPeak, 0.5 * fall * (1.0 - molten));
            albedo *= mix(1.0, 0.35, exp(-max(sd, 0.0) / 0.004)) * (1.0 - 0.6 * joints);
            albedo = mix(albedo, colorLow * (0.75 + 0.9 * skinTone), covered) * (1.0 - open);
            // Its relief: the cracks sunk, levees along them, the crust's plates riding high, joints as grooves.
            // (The terrain's mesh holds the larger of it.)
            float carved = terrainMesh ? 0.1 : 1.0;
            lavaRise = carved * (-0.0008 * open * broken + 0.0005 * exp(-max(sd, 0.0) / 0.002) * (1.0 - molten))
                     - 0.0002 * groove * joints;
            plateSlope *= covered;
            if (!terrainMesh) lavaRise += covered * plates;
            if (afar > 0.0) {
                LavaAfar crust = lavaAfar(n0, so, sd, h, v, foot, colorLow, colorHigh, colorPeak, hottest, 1.0);
                albedo = mix(albedo, crust.albedo * laid, afar);
                emission = mix(emission, crust.light, afar);
                afarSlope = afar * (1.0 - 0.7 * sulphur) * crust.slope;
                lavaRise *= 1.0 - afar;
                bumpShare *= 1.0 - afar;
            }
        }
        if (lava > 0.0 && terrainMesh) {
            vec3 rise = (bumpShare * bumpSlope + plateSlope) * (1.0 - sea);
            Nb = normalize(Nb - mat3(mWorldIT) * (rise - n0 * dot(rise, n0)) / max(length(mat3(mWorldIT) * n0), 1e-12));
            // The rest of its relief is broad: it shows where a pixel is wide enough for its neighbours' differences.
            float broad = smoothstep(5e-7, 4e-6, foot);
            if (broad > 0.0) Nb = bumped(Nb, pos, broad * lavaRise * rPlanet * (1.0 - sea));
        } else if (lava > 0.0) {
            Nb = bumped(Nb, pos, (rock.x * bumpShare + lavaRise) * rPlanet * (1.0 - sea));
        }
        if (afar > 0.0) Nb = normalize(Nb - mat3(mWorldIT) * afarSlope / max(length(mat3(mWorldIT) * n0), 1e-12));

        // Mountains' shadows toward the star: a few steps along its direction over the map.
        float NLp = dot(n0, Lp);
        if (relief > 0.0 && NLp > -0.05) {
            float occ = 0.0;
            for (int i = 1; i <= 5; ++i) {
                float d = 0.0025 * float(i);
                vec3 sp = normalize(n0 + Lp * d);
                float rise = d * max(0.02, NLp) * 40.0 / relief;
                float there = max(textureLod(surface, sp, mapLod).x, floorH);
                occ = max(occ, saturate((there - max(h, floorH) - rise) * 12.0));
            }
            shadow *= 1.0 - 0.75 * occ;
        }
    }

    // Clouds. From far off a layer painted on the ground, casting its shadow toward the star; from near them
    // (`cloudsNear`, on the terrain's mesh) they stand over the ground (light/clouds draws them), and shade it by
    // their own shape.
    float cloudsNear = 0.0;
    float airNear = 0.0;     // how far the weather's haze stands over the ground: as far as the ground is seen
    float eyeAltM = 1e9;
    float groundM = 0.0;
    float overcast = 0.0;    // the cover overhead, near the eye
    float cloudLit = 1.0;    // how much of the star's light its painted clouds take, by their shape
    float muStar = dot(n0, Lp);
    vec3 eyeP = vec3(0.0);   // the eye in the planet's frame (radii)
    Weather weather = Weather(0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
    bool streaked = !terrainMesh && style > 0.5 && style < 1.5;  // a giant's clouds
    Cyclones storms = Cyclones(n0, 0.0, 0.0, 1.0);
    if (!streaked && (cloudAmount > 0.0 || (terrainMesh && !kFromAfar && air > 0.0))) {
        storms = cyclones(turned(n0, weatherTurn.xy));
    }
    if (terrainMesh && !kFromAfar && air > 0.0) {
        eyeP = toLocal * (eye - origin);
        eyeP *= length(eye - origin) / rPlanet / max(length(eyeP), 1e-30);
        eyeAltM = (length(eyeP) - 1.0) * terrainRadiusM;
        groundM = max((map.x - 0.5) * terrainRelief * terrainRadiusM, 0.0);
        airNear = cloudsStand(eyeAltM);
        cloudsNear = airNear;
        // Past the way the clouds are marched, seen from over them, they are painted as from afar.
        cloudsNear *= 1.0 - smoothstep(0.55, 1.0, length(pos - eye) / rPlanet * terrainRadiusM / kCloudFarM)
                          * smoothstep(3000.0, 6000.0, eyeAltM);
        if (airNear > 0.0) weather = weatherAt(n0, cloudPlace(storms, 0.0, weatherTurn), groundM, muStar);
    }
    if (cloudAmount > 0.0) {
        float seen = max(length(pixelWidth(n0)), 1e-7), hides = cloudHides();
        CloudPlace at = CloudPlace(n0, 0.0, 1.0, 0.0, 0.0);
        if (!streaked) at = cloudPlace(storms, seen, weatherTurn);
        if (cloudsNear < 1.0) {
            // The clouds some way toward the star: they shade the ground here, and these clouds where they stand
            // higher.
            vec3 toward = normalize(n0 + Lp * max(0.0008, 1.5 * seen));
            CloudPaint over, ahead;
            if (streaked) {
                over = giantClouds(n0, cloudAmount, seen);
                ahead = giantClouds(toward, cloudAmount, seen);
            } else {
                over = cloudPaint(at, cloudPlaceBeside(at, toward, seen), cloudAmount, seen, ahead);
            }
            // Only their thin edges let the ground through, so from afar they hide as much of it as near the eye.
            float thick = smoothstep(-0.02, 0.4, over.deep);
            cover = over.cover * mix(0.8, 1.0, smoothstep(0.0, 0.12, over.deep)) * hides * (1.0 - cloudsNear);
            // Lit by their shape, and the brighter the thicker they are (a thin cloud sends back half as much of the
            // star's light as a deep one), short of white in the main, so their sunlit sides and their tops stand out.
            cloudLit = clamp(0.68 + 2.0 * (over.deep - ahead.deep), 0.4, 0.92) * mix(0.5, 1.0, thick);
            float shade = ahead.cover * hides;
            // From orbit a cloud hides and shades by its thickness: thin ones are veils, only the thickest are white.
            float far = smoothstep(3e-5, 5e-4, seen);
            if (far > 0.0) {
                float depth = cloudDepth * cloudThick(over.deep), aheadDepth = cloudDepth * cloudThick(ahead.deep);
                cover = mix(cover, (1.0 - exp(-depth)) * (1.0 - cloudsNear), far);
                float lit = mix(0.36, 0.8, 1.0 - exp(-0.3 * depth)) + 1.1 * (over.deep - ahead.deep);
                cloudLit = mix(cloudLit, clamp(lit, 0.2, 0.85), far);
                shade = mix(shade, 1.0 - exp(-aheadDepth), far);
            }
            broadShadow *= 1.0 - 0.6 * shade * (1.0 - cover) * (1.0 - cloudsNear);
        }
        if (cloudsNear > 0.0) {
            overcast = hides * cloudCover(at, cloudAmount) * cloudsNear;
            broadShadow *= mix(1.0, cloudShade(n0, Lp, muStar, terrainRadiusM, groundM, cloudAmount),
                               cloudsNear);
        }
    }

    // Ash from its volcanoes, and the ash's shadow toward the star.
    vec2 ash = vec2(0.0);
    float ashToward = 0.0;
    if ((volcanoes > 0.0 || lava > 0.0) && style < 0.5) {
        ash = ashAt(n0, time, detailFade(length(pixelWidth(n0)), 300.0));
        ashToward = ashAt(normalize(n0 + Lp * 0.01), time, 0.0).x;
        if (lava > 0.0 && air > 0.0 && airNear < 1.0) {
            vec3 so = lavaSeedOffset(seed);
            float smokeFoot = length(pixelWidth(n0));
            ash.x = max(ash.x, lavaSmoke(n0, so, seed, time, smokeFoot));
            ashToward = max(ashToward, lavaSmoke(normalize(n0 + Lp * 0.003), so, seed, time, smokeFoot));
        }
        // Near the eye its smoke stands over the ground (light/clouds draws it).
        ash *= 1.0 - airNear;
        ashToward *= 1.0 - airNear;
        broadShadow *= ashShade(ash, ashToward);
    }
    // Mist takes part of the star's light and spreads it over the ground, into the shadows too.
    vec2 misted = mistLight(weather.mist * airNear, muStar);
    float mistSpread = misted.y * broadShadow;
    broadShadow *= misted.x;
    shadow *= broadShadow;

    // What stands between the point and the star (the including material's: the terrain's own shadow).
    shadow *= planetSunShadow(place, N, L);
#ifdef PLANET_ROCK_SHADE
    // And the loose rocks on it, which hide some of its sky as well.
    if (!kFromAfar && sea < 1.0) {
        float metre = terrainRadiusM / rPlanet;
        // Their shadows fall over the mesh's plane, not its bumps, which only turn the ground from the sky they hide.
        vec2 left = rockShade(vertNormal.yz, normalize(toLocal * N), normalize(toLocal * Nb), Lp, terrainRadiusM,
                              length(pos - eye) * metre, groundFootprint(N) * terrainRadiusM);
        shadow *= left.x;
        skyView *= left.y;
#ifdef PLANET_TREES
        // Its trees' shade, where they are drawn; the woods past them hold their own.
        if (woods.trees * treesNear.x > 0.0) {
            float mean = 1.0 - 0.8 * woodsShade(woods.trees, woods.height, woods.crown, dot(n0, Lp));
            float under = treeShade(vertNormal.yz, normalize(toLocal * N), Lp, terrainRadiusM,
                                    length(pos - eye) * metre, groundFootprint(N) * terrainRadiusM, mean);
            shadow *= mix(1.0, under, treesNear.x);
            skyView *= 1.0 - 0.6 * woods.trees * treesNear.x;
        }
#endif
    }
#endif

    // Lit: the terrain's slope against the star, softened at the terminator by the air.
    float terminator = smoothstep(-0.06 - 0.1 * air, 0.12, NL);
    float mu0 = max(0.0, dot(Nb, L));
    float lit = mu0 * terminator;
    // An airless body's regolith scatters light back toward the star (Lommel-Seeliger): its disk
    // lit evenly to the limb, not darkened as a smooth sphere's, and brighter still when the star
    // is behind the eye (the opposition surge).
    float regolith = 1.0 - smoothstep(0.0, 0.1, air);
    if (regolith > 0.0) {
        float mu = max(0.0, dot(Nb, -V));
        float ls = 2.0 * mu0 / (mu0 + mu + 1e-4);
        float phase = acos(clamp(dot(L, -V), -1.0, 1.0));
        float surge = 1.0 + 0.25 * exp(-phase / 0.08);
        // Dark regolith scatters once (Lommel-Seeliger); bright ice many times, nearer Lambert.
        float bright = dot(albedo, vec3(0.3, 0.59, 0.11));
        float single = 0.75 * (1.0 - smoothstep(0.1, 0.5, bright));
        lit = mix(lit, mix(mu0, ls, single) * surge * terminator, regolith);
    }
    vec2 ringed = ringLight(pos - origin, L);
    // The star's light: its black body's colour (Renderer:setStarLight, 1.5 for the Sun's brightness).
    vec3 sun = kExposure * (ubo_starLight.xyz / 1.5) * ringed.x;
    // The star's light on the sky over it, which its ring's shadow takes less of; and the ground's share of that.
    vec3 sunSky = kExposure * (ubo_starLight.xyz / 1.5) * ringed.y;
    float under = ringed.x / ringed.y;
    // What the air leaves of it here: a low star's light reddened. The far body's sphere lies at the sea's level, and
    // its large triangles dip kilometres under that, into air far denser than its ground's: there the ground stands
    // as high as the terrain's mesh has it.
    float groundR = rPlanet * (1.0 + groundUp);
    vec3 lightAt = terrainMesh ? pos - origin : normalize(pos - origin) * groundR;
    vec3 beamT = sunThroughAir(lightAt, L, rPlanet, rAtmo, sky, haze, air);
    vec3 color = albedo * lit * shadow * sun * beamT;
    vec3 skyOver = vec3(0.0);  // the sky's light on its painted clouds
    if (skyView > 0.0) {
        float mu = dot(n0, Lp);
        // The sky's light, as bright and as blue as the sky drawn over the ground (gen/planet_sky_light, by the
        // star's height); after sunset it fades with the air still lit overhead. The ground and the air trade
        // light: of what the ground sends up, the air sends its spherical albedo back down, again and again,
        // more of it over bright ground and in blue (Bruneton and Neyret's ground term).
        vec3 skyLit = vec3(0.0);
        if (air > 0.0) {
            vec3 airAlbedo = planetAirAlbedo(rPlanet, rAtmo, sky, haze, air);
            skyLit = planetSkyShare(mu, beamT);
            skyOver = sunSky * skyLit;
            if (overcast > 0.0) skyLit = cloudedSky(skyLit, beamT * max(mu, 0.0) * under, overcast);
            skyLit += beamT * max(mu, 0.0) * mistSpread * under;
            skyLit /= 1.0 - albedo * airAlbedo;
        }
        // Level ground's light round it: the star's (through the air, under the clouds' and ash's shadow) and
        // the sky's, as a white surface shows it.
        vec3 levelLit = sunSky * (beamT * max(mu, 0.0) * broadShadow * under + skyLit);
        // The ground faces the sky over `skyView` of its view and is lit by it there; over the rest it faces the
        // ground round it, taken to be as bright as itself and as lit as level ground, and is lit by the light
        // that ground sends back: a shadowed slope by the sunlit ground before it, most over snow, ice and sand,
        // and on an airless world the only light a shadow gets but for the nebulae's.
        color += albedo * (sunSky * skyLit * skyView + albedo * levelLit * (1.0 - skyView)) * (1.0 - sea);
    }
    sun *= beamT;
    sunSky *= beamT;

    // The sun's glint on the sea.
    if (sea > 0.0 && !terrainMesh) {
        vec3 R = reflect(-L, N);
        float glint = pow(max(0.0, dot(R, -V)), 120.0) * 0.35 + pow(max(0.0, dot(R, -V)), 16.0) * 0.04;
        color += sun * glint * sea * (1.0 - cover) * terminator * shadow;
    }
    // Close up, the sea's surface: waves drifting with the wind (smoothed away where a pixel spans them, their
    // glint spreading as they are), the sky they reflect (more of it the lower the eye looks), the light
    // scattered back from beneath, and the star's glint.
    if (sea > 0.0 && terrainMesh) {
        vec3 upW = normalize(mat3(mWorldIT) * n0), Nw = upW;
        // What the waves no pixel resolves leave: a rougher sea far off.
        float rough = 1.0;
        if (!kFromAfar) {
            vec3 tw1 = normalize(cross(abs(n0.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0), n0));
            vec3 tw2 = cross(n0, tw1);
            uint waveSalt = uint(seed * 65535.0) + 1400u;
            float footW = groundFootprint(upW);
            rough = smoothstep(0.02, 2.0, footW * terrainRadiusM);
            vec3 drift1 = (tw1 * 1.3 + tw2 * 0.4) * (time / terrainRadiusM);
            vec3 drift2 = (tw1 * 0.6 - tw2 * 0.9) * (time / terrainRadiusM);
            vec4 w1 = groundNoise(PlanetPoint(pp.hi, pp.lo + drift1), 7.0, terrainRadiusM, footW, waveSalt);
            vec4 w2 = groundNoise(PlanetPoint(pp.hi, pp.lo + drift2), 2.3, terrainRadiusM, footW, waveSalt + 1u);
            vec4 w3 = groundNoise(PlanetPoint(pp.hi, pp.lo + 1.7 * drift1), 0.6, terrainRadiusM, footW, waveSalt + 2u);
            vec3 wslope = (0.05 * 7.0 * w1.yzw + 0.05 * 2.3 * w2.yzw + 0.05 * 0.6 * w3.yzw) / terrainRadiusM;
            wslope -= n0 * dot(wslope, n0);
            Nw = normalize(mat3(mWorldIT) * normalize(n0 - wslope));
        }
        float cosV = max(dot(Nw, -V), 0.0);
        // Their slopes (0.2 as a wind raises them) turn the sea a flat look sees away from a mirror: it shows a
        // third of the sky, and higher sky than the horizon's (Bruneton et al. 2010's mean Fresnel term).
        float slopes = 0.2 * rough;
        float fresnel = 0.02 + 0.98 * pow(1.0 - cosV, 5.0 * exp(-2.69 * slopes)) / (1.0 + 22.7 * pow(slopes, 1.5));
        vec3 R = reflect(V, Nw);
        float lowestR = 0.02 + slopes;
        if (dot(R, upW) < lowestR) R = normalize(R + upW * (lowestR - dot(R, upW)));
        vec3 transR;
        vec3 skyR = atmospherePlanetSpan(R, pos - origin, 1e30, rPlanet, rPlanet, rAtmo, sky, haze, air,
                                         kFromAfar ? 5 : iSteps, transR).xyz;
        float specPow = mix(1500.0, 90.0, rough);
        float glint = pow(max(dot(R, L), 0.0), specPow) * (specPow + 8.0) / 25.0;
        // The light the water sends back up: the star's through the surface, and the sky's.
        vec3 body = water * sunSky * (max(dot(upW, L), 0.0) * shadow * under + 0.15);
        vec3 seaColor = mix(body, skyR, fresnel) + sun * glint * fresnel * shadow * terminator;
        color = mix(color, seaColor, sea * (1.0 - cover));
    }

    // Bare ice mirrors the sky and its star as water does, but lies still: a little dulled by its cracks and scratches.
    if (iceShine > 0.0 && terrainMesh) {
        vec3 upW = normalize(mat3(mWorldIT) * n0);
        float fresnel = 0.018 + 0.8 * pow(1.0 - max(dot(upW, -V), 0.0), 5.0);
        vec3 R = reflect(V, upW);
        float lowestR = 0.06;
        if (dot(R, upW) < lowestR) R = normalize(R + upW * (lowestR - dot(R, upW)));
        vec3 skyR = vec3(0.0), transR;
        if (air > 0.0) skyR = atmospherePlanetSpan(R, pos - origin, 1e30, rPlanet, rPlanet, rAtmo, sky, haze, air,
                                                   kFromAfar ? 5 : iSteps, transR).xyz;
        float glint = pow(max(dot(R, L), 0.0), 180.0) * 188.0 / 25.0;
        color = mix(color, color * (1.0 - fresnel) + (skyR + sun * glint * shadow * terminator) * fresnel,
                    iceShine * (1.0 - cover));
    }

    // The clouds over it, lit with a soft edge (light through their tops past the terminator), and by the sky, as
    // those that stand over the ground near the eye are.
    float cloudLight = smoothstep(-0.12, 0.45, NL) * (0.75 + 0.25 * max(0.0, NL));
    color = mix(color, cloudColor * (cloudLight * cloudLit * sun + 0.45 * skyOver), cover);
    // The ash over it, grey under air, pale frost falling back on an airless world; the vent's
    // glow lights the column from below.
    vec3 ashColor = air > 0.02 ? vec3(0.3, 0.29, 0.25) : vec3(0.55, 0.55, 0.56);
    // Ash in the shadow of denser ash toward the star is darker: its billows stand out.
    float ashLit = 1.0 - 0.5 * saturate((ashToward - ash.x) * 2.0);
    color = mix(color, ashColor * cloudLight * sun * ashLit, 0.9 * ash.x);

    // The nebula's light from the sky round this point: what lights the night side, faintly, in
    // the nebula's colour (broad: a blurred mip, so none of the nebula's structure maps onto it).
    vec3 skyLight = skyBrightness * linear(textureLod(irMap, N, 10.0).xyz);
    color += mix(albedo, cloudColor, cover) * skyLight * 0.4;
    // Its settlements' lights on the night side, through its clouds.
    color += kCityGlow * cityLight * (1.0 - smoothstep(-0.12, 0.06, NL)) * (1.0 - 0.75 * cover) * (1.0 - 0.8 * ash.x);
    // Lava glows on the night side as well, through its clouds.
    color += emission * (1.0 - 0.7 * cover) * (1.0 - 0.8 * ash.x);
    float ventKelvin = kLavaEdge * 1.3;
    color += blackbody(ventKelvin) * pow(ventKelvin / max(lavaHeat, kLavaEdge), 4.0) * kLavaGlow * ash.y;

    // The air between the eye and this point: the light it scatters toward the eye, and what it lets
    // through of the ground's, by colour. On the far body the ray ends where it meets the sphere of its ground's
    // height, or comes nearest to it past the limb.
    vec3 trans;
    float airTo = length(pos - eye);
    if (!terrainMesh) {
        float mid = -dot(eye - origin, V);
        vec3 nearest = eye - origin + mid * V;
        airTo = max(mid - sqrt(max(groundR * groundR - dot(nearest, nearest), 0.0)), 0.0);
    }
    vec4 atmo = atmospherePlanetSpan(V, eye - origin, airTo, 0.0, rPlanet, rAtmo, sky, haze, air,
                                     kFromAfar ? 8 : iSteps, trans);
    color = atmo.xyz + color * trans;
    // The weather in between: the haze under the clouds. (The clouds themselves come over it after: light/clouds.)
    if (airNear > 0.0 && weather.rain + weather.dust + weather.mist > 0.0) {
        float distM = length(pos - eye) / rPlanet * terrainRadiusM;
        vec3 rdP = normalize(toLocal * V);
        vec3 upP = normalize(eyeP);
        vec3 star = kExposure * (ubo_starLight.xyz / 1.5);
        vec3 beamAtEye = sunThroughAir(eye - origin, L, rPlanet, rAtmo, sky, haze, air);
        // Past 2 km the eye may stand in other weather than the ground it sees.
        Weather here = weather;
        if (distM > 2000.0) {
            float lowM = max((textureLod(surface, upP, 0.0).x - 0.5) * terrainRelief * terrainRadiusM, 0.0);
            here = weatherAt(upP, lowM, dot(upP, Lp));
        }
        vec3 beamEye, skyEye;
        hazeLights(eyeP, Lp, star, beamAtEye, beamEye, skyEye);
        float endM = heightAlongM(eyeAltM, dot(rdP, upP), distM, terrainRadiusM) - hazeGroundM(groundM, distM);
        vec3 depth = hazeTo(here, weather, eyeAboveM(eyeP, terrainRadiusM), endM, distM);
        vec4 airborne = weatherHaze(depth, beamEye, skyEye, plants > 0.0 ? dryColor : colorHigh, dot(V, L));
        color = airborne.rgb * airNear + color * mix(1.0, airborne.a, airNear);
    }

    setAlbedo(color);
    setAlpha(1.0);
    setDepth();
    setNormal(N);
    // How white it is where neither clouds nor the air hide it: sand is under half as bright, old snow and ice over.
    float seen = (1.0 - cover) * (1.0 - ash.x) * clamp(dot(trans, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
    // A lava world's is black, but for one that sulphur covers, which is neither.
    setGroundWhite(lava > 0.0 ? -seen * smoothstep(0.3, 0.2, dot(colorHigh, vec3(0.2126, 0.7152, 0.0722)))
                   : seen * smoothstep(0.45, 0.65, dot(albedo, vec3(0.2126, 0.7152, 0.0722))));
    setMaterial(Material_NoShade);
}
