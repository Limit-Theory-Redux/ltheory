#include fragment
#include deferred
#include math
#include color
#include gamma
#include noise
#include blackbody
#include volcano
#include scattering2
#include draw_block
#include planet_ring
#include space_fog

// Per-draw values of the group-2 draw block (see MaterialDefs.lua).
#define origin (mWorld[3].xyz)    // camera-relative position of the planet
#define rPlanet (drawScale.x)     // the body's scale
#define rAtmo (rPlanet * atmoScale) // follows the body's scale when it changes
#define time (drawUser[0].x)      // cloud motion time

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
  float tau = opticalDepth(x, 0.002, ringStructureSalt(), fine);
  // The same slant floor as the ring's own lighting (it has a thickness).
  return exp(-tau / sqrt(Ln * Ln + 0.04));
}
uniform samplerCube surface;

// Albedo to the light the planet's pixels are drawn at, under its star's full light.
const float kExposure = 1.5;
const vec3 kIce = vec3(0.78, 0.8, 0.84);

// The share of a roughly normal field below its level: where a cover's edge sits (as gen/planet).
float levelFor(float share) {
  share = clamp(share, 0.001, 0.999);
  return 0.5 + 0.085 * log(share / (1.0 - share));
}

// A direction turned about the planet's axis by `angle` (winds: the clouds and a giant's bands
// drift along the latitudes).
vec3 turned(vec3 p, float angle) {
  float c = cos(angle), s = sin(angle);
  return vec3(c * p.x - s * p.z, p.y, s * p.x + c * p.z);
}

// How bright the hottest lava glows over the crust lit by the full star (the bloom carries it).
const float kLavaGlow = 7.0;
const float kLavaEdge = 950.0;   // the lava's temperature at its edge (K)
const float kCrustSkin = 45.0;   // slabs of crust across a radian of a lava lake

// The seams between slabs of crust floating on a lava lake: the distance (in slabs) from `p` to the
// nearest seam, half the gap between its nearest and next nearest slab centres.
float slabSeam(vec3 p) {
  vec3 f = floor(p);
  float d1 = 1e30, d2 = 1e30;
  for (int x = -1; x <= 1; ++x)
  for (int y = -1; y <= 1; ++y)
  for (int z = -1; z <= 1; ++z) {
    vec3 c = f + vec3(float(x), float(y), float(z));
    vec3 r = c + 0.15 + 0.7 * noise3(noise(vec4(c, 5.3)) * 113.1);
    float d = length(p - r);
    if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
  }
  return 0.5 * (d2 - d1);
}

// The ash over `p` from the active volcanoes at time `t`: x its density, y how much of it its vent lights
// from below. Under air, a column over each vent blown downwind into a plume that widens and billows;
// under none, an umbrella that falls back round the vent. Each eruption waxes and wanes on its own.
vec2 ashAt(vec3 p, float t) {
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
      float wind = (noise(vec4(v.xyz, seed + 5.0)) > 0.5 ? 0.0 : PI) + 0.6 * (noise(vec4(v.xyz, seed + 6.0)) - 0.5);
      vec2 dir = vec2(cos(wind), sin(wind));
      float x = dot(l, dir), y = dot(l, vec2(-dir.y, dir.x));
      float reach = 0.15 + 0.3 * pulse;
      float width = 0.25 * v.w + 0.4 * max(x, 0.0);
      float along = smoothstep(-0.2 * v.w, 0.2 * v.w, x) * pow(saturate(1.0 - x / reach), 1.5);
      vec3 q = vec3((x - t * 0.0004) / max(width, 1e-3) * 1.5, y / max(width, 1e-3) * 1.5, salt);
      float billow = 0.6 * smoothNoise(q * 2.0) + 0.4 * smoothNoise(q * 5.0 + 7.0);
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

// The cloud cover's density at `p`: two layers of the cloud field, drifting at their own speeds.
float cloudDensity(vec3 p, float t) {
  float lat = asin(clamp(p.y, -1.0, 1.0));
  float wind = 0.6 + 0.4 * cos(lat * 6.0);
  float a = texture(surface, turned(p, wind * t * 0.0012)).z;
  float b = texture(surface, turned(p.zyx * vec3(1.0, 1.0, -1.0), wind * t * 0.0007)).z;
  float field = 0.7 * a + 0.3 * b;
  float level = levelFor(1.0 - clouds);
  return smoothstep(level - 0.05, level + 0.12, field) * smoothstep(0.0, 0.05, clouds);
}

void main() {
    vec3 L = starDir;
    vec3 N = normalize(normal);
    vec3 V = normalize(pos - eye);
    float NL = dot(N, L);
    // The star's direction in the planet's own frame (its surface map turns with it).
    mat3 toLocal = transpose(mat3(mWorldIT));
    vec3 Lp = normalize(toLocal * L);
    vec3 n0 = normalize(vertPos);
    float lat = asin(clamp(n0.y, -1.0, 1.0));

    vec4 map = texture(surface, n0);
    vec3 albedo;
    vec3 emission = vec3(0.0);
    vec3 Nb = N;          // the normal its terrain turns the light by
    float sea = 0.0;
    float cover = 0.0;    // cloud over it
    float shadow = 1.0;   // its clouds' and mountains' shadow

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
        float k = 0.012 * relief * heightMult;
        // About the mesh's own normal: a lumpy body's shape turns the light as well.
        vec3 nLocal = normalize(toLocal * N);
        vec3 nb = normalize(nLocal - k * (grad.x * t1 + grad.y * t2));
        Nb = normalize(mat3(mWorldIT) * nb);
        float slope = length(grad) * 0.004;

        // The ground: lowlands to highlands to peaks, bare rock on steep slopes, its variation.
        float v = map.y;
        vec3 ground = mix(colorLow, colorHigh, smoothstep(0.0, 0.45, land + 0.35 * (v - 0.5)));
        ground = mix(ground, colorPeak, smoothstep(0.45, 0.85, land + 0.2 * (v - 0.5)));
        ground = mix(ground, colorPeak * 0.85, smoothstep(0.25, 0.6, slope));
        ground *= 0.82 + 0.36 * v;
        // Cracks across an icy crust: darker, reddish lines.
        ground = mix(ground, colorLow * vec3(0.55, 0.42, 0.32), cracks * map.w);
        // Ray streaks: fresh, bright ejecta over everything round young craters.
        if (rays > 0.0) ground = mix(ground, colorPeak * 1.8, saturate(rays * map.z * 1.5));

        // The sea: deeper, darker (light absorbed on its way down and up), paler over the shelves.
        vec3 shallow = mix(oceanColor * 3.0, colorLow, 0.25);
        vec3 water = mix(shallow, oceanColor, 1.0 - exp(-depth * 14.0));
        albedo = mix(ground, water, sea);

        // Ice: polar caps, reaching further over high ground, over the sea as well.
        if (ice > 0.0) {
            float edge = 1.0 - ice;
            float polar = abs(n0.y) + 0.08 * (v - 0.5) + 0.45 * ice * land;
            float iceMask = smoothstep(edge - 0.03, edge + 0.05, polar);
            albedo = mix(albedo, kIce, iceMask);
            sea *= 1.0 - iceMask;
        }

        // Lava: molten in the crust's cracks, lakes and seas (the map's distance to it, radians), a black
        // body's glow across each: hottest at its middle, deep red at its edges, the crust next to it
        // glowing dull red as it cools; slabs of crust float on the lakes.
        if (lava > 0.0) {
            // The pixel's footprint over the surface (radians): the edges are smoothed over it, and detail
            // finer than it fades out (none of it aliases).
            float foot = length(fwidth(n0));
            float sd = map.w * 0.01;
            // Close up, the edges fray finer than the map's texels.
            float fray = (smoothNoise(n0 * 900.0) - 0.5) * (1.0 - smoothstep(4e-4, 1.1e-3, foot))
                       + 0.5 * (smoothNoise(n0 * 2300.0 + 17.0) - 0.5) * (1.0 - smoothstep(1.5e-4, 4.5e-4, foot));
            sd += 0.0009 * fray;
            float aa = max(fwidth(sd), 1e-6);
            float molten = smoothstep(aa, -aa, sd);
            float depth = max(0.0, -sd);
            // Crust over the lakes: slabs with molten seams between them, a pixel's average from afar.
            float skin = smoothstep(0.006, 0.012, depth);
            float slabs = 1.0 - smoothstep(0.06 / kCrustSkin, 0.18 / kCrustSkin, foot);
            float crust = 0.85 * skin;
            if (skin * slabs > 0.0) {
                float seam = slabSeam(n0 * kCrustSkin);
                float seamAa = foot * kCrustSkin;
                crust = skin * mix(0.85, smoothstep(0.06 - seamAa, 0.06 + seamAa, seam), slabs);
            }
            float open = molten * (1.0 - crust);
            // Its temperature across a crack (deeper: hotter), and the crust's dull glow beside it.
            float heat = pow(saturate(depth / 0.006), 0.7);
            float hottest = max(lavaHeat, kLavaEdge);
            float kelvin = mix(kLavaEdge, hottest, heat * (1.0 - 0.3 * skin));
            float cooling = exp(-max(sd, 0.0) / 0.0025) * (1.0 - molten) + 0.3 * molten * crust;
            float coolKelvin = 0.75 * kLavaEdge;
            emission = kLavaGlow * (blackbody(kelvin) * pow(kelvin / hottest, 4.0) * open
                                    + blackbody(coolKelvin) * pow(coolKelvin / hottest, 4.0) * cooling);
            albedo = mix(albedo, colorLow * 0.6, molten * crust) * (1.0 - open);
        }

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
    if (clouds > 0.0) {
        cover = cloudDensity(n0, time);
        float shade = cloudDensity(normalize(n0 + Lp * 0.012), time);
        shadow *= 1.0 - 0.55 * shade * (1.0 - cover);
    }

    // Ash from its volcanoes, and the ash's shadow toward the star.
    vec2 ash = vec2(0.0);
    if (volcanoes > 0.0 && style < 0.5) {
        ash = ashAt(n0, time);
        shadow *= 1.0 - 0.6 * ashAt(normalize(n0 + Lp * 0.01), time).x * (1.0 - ash.x);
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
    color = mix(color, ashColor * cloudLight * sun, 0.9 * ash.x);

    // The nebula's light from the sky round this point: what lights the night side, faintly, in
    // the nebula's colour (broad: a blurred mip, so none of the nebula's structure maps onto it).
    vec3 skyLight = linear(textureLod(irMap, N, 10.0).xyz);
    color += mix(albedo, cloudColor, cover) * skyLight * 0.4;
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
