#include fragment
#include deferred
#include math
#include color
#include gamma
#include noise
#include blackbody
#include lava_field
#include planet_detail
#include planet_height
#include planet_climate
#include scattering2
#include draw_block
#include planet_ring
#include space_fog

// Per-draw values of the group-2 draw block (see MaterialDefs.lua).
#define origin (mWorld[3].xyz)    // camera-relative position of the planet
#define rPlanet (drawScale.x)     // the body's scale
#define rAtmo (rPlanet * atmoScale) // follows the body's scale when it changes
#define time (drawUser[0].x)      // cloud motion time
// A terrain patch (vertex/terrain) rather than the far body's sphere: its mesh holds the relief down to its
// vertices' spacing (drawUser[2].y, radians), at drawUser[5].x planet radii per unit of height.
#define terrainMesh (drawUser[2].x > 0.5)
#define terrainSpacing (drawUser[2].y)
#define terrainRelief (drawUser[5].x)
#define terrainCentre (drawUser[4].xyz)   // the patch's centre on the sphere (`PlanetPoint`'s high part)
#define terrainCentreLo (drawUser[6].xyz) // and the rest

#group 1
layout(std140) uniform MaterialParams {
  vec3 colorLow;     // its palette (`PlanetLook`): lowlands, belts, the deck's shadow
  float heightMult;
  vec3 colorHigh;    // highlands, zones, the deck's swirls
  float ocean;       // the share of its surface under the sea
  vec3 colorPeak;    // peaks and bare rock, storms
  float atmoScale;   // atmosphere radius / planet radius
  vec3 oceanColor;   // the deep sea's colour
  float ice;         // how far its polar caps reach (and snow on high ground)
  vec3 cloudColor;
  float clouds;      // cloud cover
  vec3 sky;          // its air's Rayleigh scattering by colour
  float air;         // how thick its air is (0: none)
  vec3 ringNormal;   // the plane of the planet's ring (world), if it has one
  float ringInner;   // its radii (world units); ringOuter 0: no ring
  float ringOuter;
  float ringSeed;    // the ring's seed: the same structure as its shader draws
  float haze;        // its air's dust and droplets
  float relief;      // the depth of its terrain's shading
  float style;       // 0 terrain, 1 bands, 2 deck
  float bands;       // belts round a giant
  float storms;
  float cracks;      // crack lines across an icy crust
  float rays;        // bright streaks round young craters (in the map's cloud channel: no clouds with them)
  float lava;        // how much of a cracked crust's lava shows
  float lavaHeat;    // its hottest lava's temperature (K): the black body its glow is
  float volcanoes;   // the share of its volcanoes that are active (include/volcano)
  float seed;        // its surface's seed (as its map was baked with: where its volcanoes stand)
  float craters;     // its terrain's craters and maria (include/planet_height), for its detail close up
  float maria;
  float cities;      // its settlements' records in `cityData` (include/city_lights); 0 none
  float roads;       // the highways' records after them
  vec3 dryColor;     // a world with plants: its bare ground where too dry or too cold for them
  float hasClimate;  // 1 once its climate map is given (`climate`, `climateWind`: `PlanetClimate`)
  float climateRelief; // m of height per unit of its surface map's (`ClimateMap.relief`)
  float season;      // 0..1 of its year from its northern spring equinox, its climate's
  float plants;      // how much of its ground plants cover where warm and wet enough
  float ringDepth;   // its ring's densest zones' optical depth (RingOptics: a dense ring's ~3, a faint one's far less)
};

// The sunlight left past the planet's ring: the ray from this point toward the
// sun against the ring plane, through the ring's optical depth where it hits
// (the dark bands a ring lays across its planet).
float ringTransmittance(vec3 p, vec3 L) {
  if (ringOuter <= 0.0) return 1.0;
  vec3 n = normalize(ringNormal);
  float Ln = dot(L, n);
  if (abs(Ln) < 1e-4) return 1.0;
  float t = -dot(p, n) / Ln;
  if (t <= 0.0) return 1.0;
  float x = (length(p + L * t) - ringInner) / (ringOuter - ringInner);
  if (x <= 0.0 || x >= 1.0) return 1.0;
  ringSeedBits = floatBitsToUint(ringSeed);
  float fine;
  float tau = opticalDepth(x, 0.002, ringStructureSalt(), fine) * ringDepth;
  // The same slant floor as the ring's own lighting (it has a thickness).
  return exp(-tau / sqrt(Ln * Ln + 0.04));
}
uniform samplerCube surface;
uniform samplerCube climate;      // its climate map (`ClimateMap.cubes`), a texel a cell
uniform samplerCube climateWind;  // and its winds
uniform sampler2D cityLights;  // its settlements' light maps (include/city_lights), a tile each
uniform sampler2D cityData;   // its settlements (include/city_lights), read texel by texel
#include city_lights

// Albedo to the light the planet's pixels are drawn at, under its star's full light.
const float kExposure = 1.5;
const vec3 kIce = vec3(0.78, 0.8, 0.84);

// The share of a roughly normal field below its level: where a cover's edge sits (as gen/planet).
float levelFor(float share) {
  return planetSeaLevel(share);
}

// A direction turned about the planet's axis by `angle` (winds: the clouds and a giant's bands
// drift along the latitudes).
vec3 turned(vec3 p, float angle) {
  float c = cos(angle), s = sin(angle);
  return vec3(c * p.x - s * p.z, p.y, s * p.x + c * p.z);
}

// How bright a settlement's centre is at night (the bloom and the tone map carry a metropolis's core).
const float kCityGlow = 1.4;

// How bright the hottest lava glows over the crust lit by the full star (the bloom carries it).
const float kLavaGlow = 7.0;
const float kLavaEdge = 950.0;   // the lava's temperature at its edge (K)
const float kCrustSkin = 45.0;   // slabs of crust across a radian of a lava lake

// A step from 0 to 1 across `edge`, linear over `aa` either side (any width, even wider than the step).
float aaStep(float edge, float aa, float x) {
  return saturate((x - edge) / max(2.0 * aa, 1e-6) + 0.5);
}

// The ash over `p` from the active volcanoes at time `t`: x its density, y how much of it its vent lights
// from below; `fine` (0..1) adds its finer billows. Under air, a column over each vent blown downwind into
// a plume that widens and billows; under none, an umbrella that falls back round the vent. Each eruption
// waxes and wanes on its own.
vec2 ashAt(vec3 p, float t, float fine) {
  vec2 ash = vec2(0.0);
  int n = volcanoCount(volcanoes);
  for (int i = 0; i < kVolcanoes; ++i) {
    if (i >= n) break;
    vec4 v = volcanoAt(i, seed);
    if (dot(p, v.xyz) < 0.93) continue;
    vec2 l = volcanoLocal(p, v.xyz);
    float salt = float(i) * 3.7;
    float pulse = 0.6 + 0.4 * sin(t * 0.02 + salt * 1.9);
    float vent = exp(-dot(l, l) / pow2(0.25 * v.w));
    float plume;
    if (air > 0.02) {
      // The prevailing wind, east or west, turned a little at each vent.
      float wind = (noise(vec4(v.xyz, seed + 5.0)) > 0.5 ? 0.0 : PI)
                 + 0.6 * (noise(vec4(v.xyz, seed + 6.0)) - 0.5);
      vec2 dir = vec2(cos(wind), sin(wind));
      float x = dot(l, dir), y = dot(l, vec2(-dir.y, dir.x));
      float reach = 0.15 + 0.3 * pulse;
      float width = 0.25 * v.w + 0.4 * max(x, 0.0);
      float along = smoothstep(-0.2 * v.w, 0.2 * v.w, x) * pow(saturate(1.0 - x / reach), 1.5);
      vec3 q = vec3((x - t * 0.0004) / max(width, 1e-3) * 1.5, y / max(width, 1e-3) * 1.5, salt);
      float billow = 0.6 * smoothNoise(q * 2.0) + 0.4 * smoothNoise(q * 5.0 + 7.0);
      // Its finer billows, where the pixel is small enough to hold them.
      if (fine > 0.0) billow += fine * 0.25 * gradNoise(q * 14.0, uint(i) + 100u);
      plume = along * exp(-pow2(y / width)) * (0.8 + 1.4 * billow);
    } else {
      float r = length(l) / (v.w * (0.9 + 0.5 * pulse));
      plume = 0.6 * exp(-pow2((r - 1.0) / 0.18)) + 0.3 * (1.0 - smoothstep(0.0, 1.0, r));
    }
    ash.x = max(ash.x, saturate((plume + vent) * (0.4 + 0.6 * pulse)));
    ash.y = max(ash.y, vent * pulse);
  }
  return ash;
}

// The cloud cover's density at `p`, of `amount` (0..1): two layers of the cloud field, drifting at
// their own speeds.
float cloudDensity(vec3 p, float t, float amount) {
  float lat = asin(clamp(p.y, -1.0, 1.0));
  float wind = 0.6 + 0.4 * cos(lat * 6.0);
  float a = texture(surface, turned(p, wind * t * 0.0012)).z;
  float b = texture(surface, turned(p.zyx * vec3(1.0, 1.0, -1.0), wind * t * 0.0007)).z;
  float field = 0.7 * a + 0.3 * b;
  float level = levelFor(1.0 - amount);
  return smoothstep(level - 0.05, level + 0.12, field) * smoothstep(0.0, 0.05, amount);
}

void main() {
    vec3 L = starDir;
    vec3 N = normalize(normal);
    vec3 V = normalize(pos - eye);
    float NL = dot(N, L);
    // The star's direction in the planet's own frame (its surface map turns with it).
    mat3 toLocal = transpose(mat3(mWorldIT));
    vec3 Lp = normalize(toLocal * L);
    // On the terrain's mesh `vertPos` is the place relative to its patch's centre (both its parts).
    vec3 n0 = terrainMesh ? normalize(terrainCentre + terrainCentreLo + vertPos) : normalize(vertPos);
    float lat = asin(clamp(n0.y, -1.0, 1.0));

    vec4 map = texture(surface, n0);
    vec3 albedo;
    vec3 emission = vec3(0.0);
    vec3 Nb = N;          // the normal its terrain turns the light by
    float sea = 0.0;
    float cover = 0.0;    // cloud over it
    float shadow = 1.0;   // its clouds' and mountains' shadow
    float cloudAmount = clouds; // its cloud cover here: its climate's (`cloudiness`), else its look's
    vec3 cityLight = vec3(0.0); // its settlements' lights here

    if (style > 1.5) {
        // A cloud deck: broad swirls drifting with the wind, nothing beneath seen.
        vec4 m = texture(surface, turned(n0, time * 0.0004));
        albedo = mix(colorLow, colorHigh, smoothstep(0.32, 0.68, m.x));
        albedo = mix(albedo, colorPeak, 0.6 * smoothstep(0.5, 0.75, m.y));
    } else if (style > 0.5) {
        // A giant's bands, each drifting its own way along its latitude.
        float y = lat / (0.5 * PI);
        float jet = cos(y * max(1.0, bands) * 0.5 * PI);
        vec4 m = texture(surface, turned(n0, jet * time * 0.0006));
        albedo = mix(colorLow, colorHigh, smoothstep(0.15, 0.85, m.x));
        albedo = mix(albedo, colorPeak, smoothstep(0.1, 0.6, m.y));
        albedo *= 0.94 + 0.12 * m.z;
    } else {
        // Terrain: its height above the sea (0.5), its variation, crack lines.
        float h = map.x;
        float land = saturate((h - 0.5) * 2.0);
        float depth = saturate((0.5 - h) * 2.0);
        sea = ocean > 0.0 ? step(h, 0.5) : 0.0;

        // The terrain's slope, from the map round the point: it turns the light (the relief).
        float e = 1.5 / float(textureSize(surface, 0).x);
        vec3 up = abs(n0.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
        vec3 t1 = normalize(cross(up, n0));
        vec3 t2 = cross(n0, t1);
        float h1 = texture(surface, normalize(n0 + e * t1)).x;
        float h2 = texture(surface, normalize(n0 + e * t2)).x;
        float floorH = ocean > 0.0 ? 0.5 : 0.0;
        vec2 grad = vec2(max(h1, floorH) - max(h, floorH), max(h2, floorH) - max(h, floorH)) / e;
        float foot = length(fwidth(n0));
        // The eye's height over the ground sets how far its relief is exaggerated.
        float share = planetReliefShare(max(length(origin), rPlanet) / rPlanet - 1.0);
        float k = 0.012 * relief * heightMult * share;
        PlanetSurface ps = PlanetSurface(seed, ocean, craters, maria, volcanoes);
        if (terrainMesh) {
            // The mesh's normal holds the relief down to its vertices; the detail finer than them (and as
            // fine as the pixel shows) turns the light, at the mesh's own relief.
            grad = vec2(0.0);
            k = terrainRelief * share / kPlanetTerrainRelief;
            if (h > 0.495 && foot < terrainSpacing) {
                // The direction's offset from the centre, from the small place alone (the centre's high
                // part stands in for it where only small quantities are multiplied by it): precise however
                // fine the detail.
                vec3 c = terrainCentre;
                float lm1 = (2.0 * dot(c, vertPos) + dot(vertPos, vertPos)) / (1.0 + length(c + vertPos));
                vec3 dirOffset = (vertPos - c * lm1) / (1.0 + lm1);
                PlanetPoint pp = PlanetPoint(c, terrainCentreLo + dirOffset);
                vec3 g = planetDetailBandD(pp, h, foot, terrainSpacing, ps).yzw;
                grad = vec2(dot(g, t1), dot(g, t2));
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
        }
        // About the mesh's own normal: a lumpy body's shape turns the light as well.
        vec3 nLocal = normalize(toLocal * N);
        if (terrainMesh) {
            // The terrain's mesh stands at a lifelike height; from high up its slopes turn the light as far as
            // the far body's do.
            nLocal = normalize(n0 + share / kPlanetTerrainRelief * (nLocal - n0 * dot(nLocal, n0)));
        }
        vec3 nb = normalize(nLocal - k * (grad.x * t1 + grad.y * t2));
        Nb = normalize(mat3(mWorldIT) * nb);
        // The ground's steepness (rise over run / 3, as the far body's exaggerated relief gives it).
        float slope = length(grad) * 0.004;
        if (terrainMesh) {
            float c = max(dot(nb, n0), 0.05);
            slope = sqrt(max(1.0 - c * c, 0.0)) / c / 3.0;
        }

        // Detail finer than the map on a lava world's young crust: rough ground whose bumps turn the light,
        // and its shade.
        vec2 rock = lava > 0.0 ? rockDetail(n0, 160.0, foot, 11u) : vec2(0.0);
        float bumpH = rock.x * relief;

        // Its climate here (include/planet_climate), at its ground's height and the sea's.
        float v = map.y;
        bool climateHere = hasClimate > 0.5;
        PlanetClimate cl, clSea;
        vec3 low = colorLow, high = colorHigh;
        float jitter = 0.0;   // breaks up its climate's edges (-1..1)
        if (climateHere) {
            // Read a fraction of a cell off, by noise: its cells' straight edges never show in its snow
            // lines and its deserts' edges.
            vec3 wobble = vec3(gradNoise(n0 * 20.0, 71u), gradNoise(n0 * 20.0, 72u), gradNoise(n0 * 20.0, 73u));
            vec4 texel = texture(climate, normalize(n0 + 0.03 * wobble));
            jitter = clamp(1.2 * (v - 0.5) + 0.7 * gradNoise(n0 * 80.0, 74u), -1.0, 1.0);
            cl = planetClimate(texel, (h - 0.5) * climateRelief, season);
            clSea = planetClimate(texel, 0.0, season);
            cloudAmount = saturate(clouds * cloudiness(cl));
            // Plants where it is warm and wet enough (the palette's ground), elsewhere bare ground: sand and
            // dust where it is dry, the highlands' scrub and tundra where it is cold.
            if (plants > 0.0) {
                float cover = plants * plantCover(cl, jitter);
                vec3 bare = mix(colorHigh, dryColor, smoothstep(kMelt + 4.0, kMelt + 14.0, cl.warmest));
                low = mix(bare, colorLow, cover);
                high = mix(bare * 1.05, colorHigh, cover);
            }
        }

        // The ground: lowlands to highlands to peaks, bare rock on steep slopes, its variation.
        vec3 ground = mix(low, high, smoothstep(0.0, 0.45, land + 0.35 * (v - 0.5)));
        ground = mix(ground, colorPeak, smoothstep(0.45, 0.85, land + 0.2 * (v - 0.5)));
        ground = mix(ground, colorPeak * 0.85, smoothstep(0.25, 0.6, slope));
        ground *= (0.82 + 0.36 * v) * (1.0 + 0.22 * rock.y);
        // Flows of their own ages across a lava world's crust: lobes darker or paler than those round them.
        if (lava > 0.0) {
            float flows = gradNoise(n0 * 18.0 + 0.4 * vec3(gradNoise(n0 * 6.0, 21u)), 22u);
            ground *= 1.0 + 0.15 * flows * detailFade(foot, 18.0);
        }
        // Cracks across an icy crust: darker, reddish lines.
        ground = mix(ground, colorLow * vec3(0.55, 0.42, 0.32), cracks * map.w);
        // Ray streaks: fresh, bright ejecta over everything round young craters.
        if (rays > 0.0) ground = mix(ground, colorPeak * 1.8, saturate(rays * map.z * 1.5));

        // The sea: deeper, darker (light absorbed on its way down and up), paler over the shelves.
        vec3 shallow = mix(oceanColor * 3.0, colorLow, 0.25);
        vec3 water = mix(shallow, oceanColor, 1.0 - exp(-depth * 14.0));
        albedo = mix(ground, water, sea);

        // Ice: by its climate on a world with seas (snow needs their water): ice sheets, snow lying where
        // it is freezing, colder up its mountains, and sea ice. Else polar caps, reaching further over high
        // ground, over the sea as well.
        float iceMask = 0.0;
        if (climateHere && ocean > 0.0) {
            iceMask = mix(landSnow(cl, jitter), seaIce(clSea, jitter), sea);
        } else if (ice > 0.0) {
            float edge = 1.0 - ice;
            float polar = abs(n0.y) + 0.08 * (v - 0.5) + 0.45 * ice * land;
            iceMask = smoothstep(edge - 0.03, edge + 0.05, polar);
        }
        albedo = mix(albedo, kIce, iceMask);
        sea *= 1.0 - iceMask;
        bumpH *= 1.0 - 0.6 * iceMask;

        // Its settlements' lights, on its night side, on dry land.
        if (cities > 0.5 && NL < 0.1) {
            vec3 halo;
            cityLight = cityLights(n0, foot, int(cities + 0.5), halo) * (1.0 - sea);
            cityLight += roadLights(n0, foot, int(cities + 0.5), int(roads + 0.5)) * (1.0 - sea);
            // The light its air scatters round them: over the sea as well, more through hazier air.
            cityLight += halo * step(0.02, air) * (0.5 + haze);
        }

        // Lava: molten in the crust's cracks, lakes and seas (the map's distance to it, radians), a black
        // body's glow across each: hottest at its middle, deep red at its edges. Crust spans the narrower
        // cracks here and there, slabs of it float on the lakes; the young crust beside the lava is dark,
        // broken by cooling joints that glow where it is still hot, and lit dull red from beneath.
        if (lava > 0.0) {
            float sd = map.w * 0.01;
            // Close up, where a texel of the map spans several pixels, the field itself at the pixel near the
            // lava: cracks narrower than a texel stay sharp. Its edge follows the rock's detail.
            float texel = 1.6 / float(textureSize(surface, 0).x);
            float exact = 1.0 - smoothstep(0.25 * texel, 0.6 * texel, foot);
            if (exact > 0.0 && sd < 2.0 * texel) {
                float f = lavaField(n0, lavaSeedOffset(seed), map.x, lava);
                if (volcanoes > 0.0) f = min(f, volcanoField(n0, seed, volcanoes).y);
                sd = mix(sd, f, exact);
            }
            sd += 0.25 * rock.x;
            float aa = max(fwidth(sd), 1e-6);
            float molten = smoothstep(aa, -aa, sd);
            float depth = max(0.0, -sd);
            float fresh = exp(-max(sd, 0.0) / 0.02);
            float bridge = smoothstep(0.35, 0.7, gradNoise(n0 * 60.0, 41u))
                * (1.0 - smoothstep(0.002, 0.005, depth)) * detailFade(foot, 60.0);

            // The lakes' crust: slabs of their own sizes and shapes, seams of their own widths, finer cracks
            // across each, its edges thin and hot; a pixel's average where the slabs are too small to show.
            float skin = smoothstep(0.004, 0.009, depth);
            float slabFade = detailFade(foot, kCrustSkin * 2.0);
            // From afar, the slabs' average: denser crust here, more seams there, across the lake.
            float crust = skin * (0.78 + 0.2 * smoothstep(-0.5, 0.5, gradNoise(n0 * 14.0, 68u)));
            float slabGlow = 0.0;
            if (skin * slabFade > 0.0) {
                vec3 q = n0 * kCrustSkin + 0.7 * vec3(gradNoise(n0 * 9.0, 61u), gradNoise(n0 * 9.0, 62u),
                                                      gradNoise(n0 * 9.0, 63u));
                vec2 b = cellBorder(q, 64u);
                float width = 0.006 + 0.016 * saturate(0.5 + 0.7 * gradNoise(n0 * 25.0, 65u));
                float seamAa = foot * kCrustSkin;
                float slab = aaStep(width, seamAa, b.x);
                float fineFade = detailFade(foot, kCrustSkin * 6.0);
                if (fineFade > 0.0) {
                    vec2 c = cellBorder(q * 3.1 + 7.0, 66u);
                    slab *= 1.0 - 0.4 * fineFade * (1.0 - aaStep(0.015, 3.1 * seamAa, c.x));
                }
                // Some seams have crusted over again: dark lines where the slabs met.
                float healed = smoothstep(-0.1, 0.35, gradNoise(q * 0.6, 67u));
                slab = mix(slab, 1.0, healed);
                crust = mix(crust, skin * slab, slabFade);
                slabGlow = skin * slabFade * slab * exp(-b.x / 0.04);
            }

            // Cooling joints across the crust at two scales: dark seams, glowing where the crust is young.
            float joints = 0.0;
            float jointFade = detailFade(foot, 260.0);
            if (jointFade > 0.0) {
                float line = 1.0 - aaStep(0.04, foot * 260.0, cellBorder(n0 * 260.0, 71u).x);
                float fineFade = detailFade(foot, 700.0);
                if (fineFade > 0.0) {
                    float fine = cellBorder(n0 * 700.0, 72u).x;
                    line = max(line, 0.8 * fineFade * (1.0 - aaStep(0.035, foot * 700.0, fine)));
                }
                joints = jointFade * line * (1.0 - molten);
            }
            float jointGlow = joints * fresh * smoothstep(-0.3, 0.6, gradNoise(n0 * 90.0, 73u));
            // Heat through thin crust near the lava, mottled; even from afar.
            float mottle = mix(0.45, 0.5 + 0.5 * gradNoise(n0 * 110.0, 81u), detailFade(foot, 110.0));
            float under = fresh * fresh * smoothstep(0.3, 0.8, mottle) * (1.0 - molten);
            // The molten lava churns.
            float churn = 1.0 + 0.12 * detailFade(foot, 400.0) * gradNoise(n0 * 400.0 + vec3(time * 0.004), 91u);

            float covered = max(crust, 0.8 * bridge);
            float open = molten * (1.0 - covered);
            float heat = saturate(pow(saturate(depth / 0.006), 0.7) * churn);
            float hottest = max(lavaHeat, kLavaEdge);
            float kelvin = mix(kLavaEdge, hottest, heat * (1.0 - 0.3 * skin));
            float cooling = exp(-max(sd, 0.0) / 0.003) * (1.0 - molten) + 0.05 * molten * covered + 0.3 * slabGlow;
            float dull = 0.75 * kLavaEdge, warm = 0.85 * kLavaEdge;
            emission = kLavaGlow * (blackbody(kelvin) * pow(kelvin / hottest, 4.0) * open
                                    + blackbody(dull) * pow(dull / hottest, 4.0) * cooling
                                    + blackbody(warm) * pow(warm / hottest, 4.0) * (0.6 * jointGlow + 0.25 * under));
            albedo *= mix(1.0, 0.55, fresh) * (1.0 - 0.6 * joints);
            albedo = mix(albedo, colorLow * 0.6, molten * covered) * (1.0 - open);
            // Its relief: the cracks sunk, levees along them, slabs riding high, joints as grooves.
            bumpH += -0.0008 * open + 0.0005 * exp(-max(sd, 0.0) / 0.002) * (1.0 - molten)
                   + 0.0004 * molten * covered - 0.0002 * joints;
        }
        if (lava > 0.0) Nb = bumped(Nb, pos, bumpH * rPlanet * (1.0 - sea));

        // Mountains' shadows toward the star: a few steps along its direction over the map.
        float NLp = dot(n0, Lp);
        if (relief > 0.0 && NLp > -0.05) {
            float occ = 0.0;
            for (int i = 1; i <= 5; ++i) {
                float d = 0.0025 * float(i);
                vec3 sp = normalize(n0 + Lp * d);
                float rise = d * max(0.02, NLp) * 40.0 / relief;
                occ = max(occ, saturate((max(texture(surface, sp).x, floorH) - max(h, floorH) - rise) * 12.0));
            }
            shadow *= 1.0 - 0.75 * occ;
        }
    }

    // Clouds, and their shadows on the ground beneath (the cloud toward the star).
    if (cloudAmount > 0.0) {
        cover = cloudDensity(n0, time, cloudAmount);
        float shade = cloudDensity(normalize(n0 + Lp * 0.012), time, cloudAmount);
        shadow *= 1.0 - 0.55 * shade * (1.0 - cover);
    }

    // Ash from its volcanoes, and the ash's shadow toward the star.
    vec2 ash = vec2(0.0);
    float ashToward = 0.0;
    if (volcanoes > 0.0 && style < 0.5) {
        ash = ashAt(n0, time, detailFade(length(fwidth(n0)), 300.0));
        ashToward = ashAt(normalize(n0 + Lp * 0.01), time, 0.0).x;
        shadow *= 1.0 - 0.6 * ashToward * (1.0 - ash.x);
    }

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
    float ringT = ringTransmittance(pos - origin, L);
    // The star's light: its black body's colour (Renderer:setStarLight, 1.5 for the Sun's brightness).
    vec3 sun = kExposure * (ubo_starLight.xyz / 1.5) * ringT * nebulaLightTint(L, spaceLightTint);
    vec3 color = albedo * lit * shadow * sun;

    // The sun's glint on the sea.
    if (sea > 0.0) {
        vec3 R = reflect(-L, N);
        float glint = pow(max(0.0, dot(R, -V)), 120.0) * 0.35 + pow(max(0.0, dot(R, -V)), 16.0) * 0.04;
        color += sun * glint * sea * (1.0 - cover) * terminator * shadow;
    }

    // The clouds over it, lit with a soft edge (light through their tops past the terminator).
    float cloudLight = smoothstep(-0.12, 0.45, NL) * (0.75 + 0.25 * max(0.0, NL));
    color = mix(color, cloudColor * cloudLight * sun, cover);
    // The ash over it, grey under air, pale frost falling back on an airless world; the vent's
    // glow lights the column from below.
    vec3 ashColor = air > 0.02 ? vec3(0.3, 0.29, 0.25) : vec3(0.55, 0.55, 0.56);
    // Ash in the shadow of denser ash toward the star is darker: its billows stand out.
    float ashLit = 1.0 - 0.5 * saturate((ashToward - ash.x) * 2.0);
    color = mix(color, ashColor * cloudLight * sun * ashLit, 0.9 * ash.x);

    // The nebula's light from the sky round this point: what lights the night side, faintly, in
    // the nebula's colour (broad: a blurred mip, so none of the nebula's structure maps onto it).
    vec3 skyLight = linear(textureLod(irMap, N, 10.0).xyz);
    color += mix(albedo, cloudColor, cover) * skyLight * 0.4;
    // Its settlements' lights on the night side, through its clouds.
    color += kCityGlow * cityLight * (1.0 - smoothstep(-0.12, 0.06, NL)) * (1.0 - 0.75 * cover) * (1.0 - 0.8 * ash.x);
    // Lava glows on the night side as well, through its clouds.
    color += emission * (1.0 - 0.7 * cover) * (1.0 - 0.8 * ash.x);
    float ventKelvin = kLavaEdge * 1.3;
    color += blackbody(ventKelvin) * pow(ventKelvin / max(lavaHeat, kLavaEdge), 4.0) * kLavaGlow * ash.y;

    vec4 atmo = atmospherePlanet(V, eye - origin, rPlanet, rAtmo, sky, haze, air);
    color = atmo.xyz + color * (1.0 - atmo.w);

    FRAGMENT_CORRECT_DEPTH;

    setAlbedo(color);
    setAlpha(1.0);
    setDepth();
    setNormal(N);
    setRoughness(1.0);
    setMaterial(Material_NoShade);
}
