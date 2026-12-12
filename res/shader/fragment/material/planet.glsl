#include fragment
#include deferred
#include math
#include color
#include gamma
#include noise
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
  vec3 lavaColor;    // the glow of its lava
  float lava;        // how much of its low ground glows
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

        // Lava: the low ground and the rifts glow; the crust round them is dark.
        if (lava > 0.0) {
            float pool = 1.0 - smoothstep(lava * 0.2, lava * 0.2 + 0.04, land);
            float rift = map.w;
            // Rifts across the crust where much of it is molten; scattered vents where little is.
            float glow = max(pool * (0.4 + 0.6 * v), rift * 0.8 * smoothstep(0.15, 0.35, lava))
                * smoothstep(0.25, 0.75, v + 0.3 * rift);
            emission = lavaColor * glow * 0.7;
            albedo *= 1.0 - 0.7 * max(pool, rift);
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

    // The nebula's light from the sky round this point: what lights the night side, faintly, in
    // the nebula's colour (broad: a blurred mip, so none of the nebula's structure maps onto it).
    vec3 skyLight = linear(textureLod(irMap, N, 10.0).xyz);
    color += mix(albedo, cloudColor, cover) * skyLight * 0.4;
    // Lava glows on the night side as well, through its clouds.
    color += emission * (1.0 - 0.7 * cover);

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
