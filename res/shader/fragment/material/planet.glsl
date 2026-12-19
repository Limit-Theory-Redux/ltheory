#include fragment
#include deferred
#include math
#include color
#include noise
#include scattering2
#include draw_block
#include eclipse

// Per-draw values of the group-2 draw block (see MaterialDefs.lua).
#define origin (mWorld[3].xyz)    // camera-relative position of the planet
#define rPlanet (drawScale.x)     // the body's scale
#define rAtmo (rPlanet * atmoScale) // follows the body's scale when it changes
#define time (drawUser[0].x)      // cloud motion time

#group 1
// The planet's look (SolarSystemVisualizer, by planet type). Every field past
// color4 defaults (MaterialDefs.lua) to what the shader did before there were
// types, so a material that sets none of them looks as it always did.
layout(std140) uniform MaterialParams {
  vec3 color1;
  float heightMult;
  vec3 color2;
  float oceanLevel;
  vec3 color3;
  float atmoScale;  // atmosphere radius / planet radius
  vec3 color4;
  float cloudCover; // 0 none .. 1 the usual cover (more is thicker)
  vec3 oceanColor;
  float seaLevel;   // terrain below this (h2 above it) is sea: 0.8 the usual, 1 none, lower more
  vec3 glowColor;
  float style;      // 0 terrain, 1 gas giant bands, 2 terrain by its star (an eyeball world)
  vec3 cloudTint;
  float highlands;  // how far the high ground takes color3 (0 not at all)
  float glow;       // how bright what glows of itself is (glowMode says what that is)
  float iceCaps;    // the share of each pole under ice (0 none)
  float glowMode;   // 0 lava in the low ground, 1 the whole face (a hot giant), 2 city lights,
                    // 3 bioluminescence, 4 fissures through the crust
  float sparkle;    // glints where the light falls (diamond, crystal, bare metal; 0 none)
  vec3 sparkleColor;
  float prism;      // a crystal sheen whose colour shifts with the view (0 none)
  vec3 atmoTint;    // the air's colour: x the Rayleigh coefficients ((1, 1, 1) a blue sky)
};
uniform samplerCube surface;

const float kSpecular = 1.0;

// Terrain height from noise
float heightFn(float h, int octaves, float roughness) {
    float total = 1.0;
    float tw = 0.0;
    float f = PI;
    float w = 1.0;
    float off = 17.371;

    for (int i = 0; i < octaves; ++i) {
        total += w * (0.5 + 0.5 * sin(f * h + off));
        tw += w;
        w *= roughness;
        f *= 2.0;
        off += 2.3337;
    }
    total /= tw;
    return 1.0 - exp(-2.0 * pow2(max(0.0, total - 0.5)));
}

// Shadow visibility along ray to sun
float visibility(vec3 p, int octaves, float roughness, float offset, float radius, float strength) {
    vec3 toStar = -starDir;
    const float samples = 8.0;
    float v = 0.0;
    for (float i = 0.0; i < samples; ++i) {
        vec3 sp = normalize(mix(p, toStar, radius * (i + 1.0) / samples));
        float h = heightFn(texture(surface, sp).x, octaves, roughness);
        float rh = h - (offset + (length(sp) - 1.0));
        v += exp(-strength * heightMult * max(0.0, rh));
    }
    return v / samples;
}

// Sample cloud texture with zonal wind (east-west flow)
float getCloudLayer(vec3 samplePos, float layerSpeed, float scale, float t) {
    float r = length(samplePos);
    float theta = acos(clamp(samplePos.y / r, -1.0, 1.0));  // Polar angle
    float phi = atan(samplePos.z, samplePos.x);  // Azimuth

    phi += layerSpeed * t;  // Zonal wind

    // Light turbulence in azimuth
    float turb = sin(samplePos.x * 3.0 + t * 0.3) * 0.01 +
                 cos(samplePos.z * 2.5 + t * 0.25) * 0.01;
    phi += turb;

    // Rebuild direction
    float sinTheta = sin(theta);
    vec3 cloudDir = vec3(
        sinTheta * cos(phi),
        cos(theta),
        sinTheta * sin(phi)
    ) * r;

    cloudDir = normalize(samplePos + (cloudDir - samplePos) * scale);

    float tex = texture(surface, cloudDir).z;
    return pow(tex, 1.4);  // Sharpen clouds
}

void main() {
    vec3 L = starDir;
    vec3 N = normalize(normal);
    vec3 V = normalize(pos - eye);
    float NL = dot(N, L);
    float light = mix(exp(-max(0.0, pow(max(0.0, 1.0 - NL), 4.0))), 1.0, 0.01);
    // In a moon's shadow, or its ring's
    float eclipsed = eclipse(pos, L, drawUser[1], drawUser[2], drawUser[3])
                   * ringShadow(pos, L, origin, drawUser[4], drawUser[5].x);
    light *= eclipsed;
    // How lit it looks: in the shadow it is night (city lights show)
    float litNL = mix(min(NL, -0.2), NL, eclipsed);

    // Sample terrain map
    vec4 map = texture(surface, vertPos);
    float h1 = heightFn(map.x, 9, 0.70);
    float h2 = heightFn(map.x, 3, 0.20);
    float latitude = abs(vertPos.y) / max(1e-6, length(vertPos));

    vec3 color;
    float crack = 0.0;
    float nightOnly = 0.0; // 1: what glows shows only in the dark (lights, life)
    if (style > 0.5 && style < 1.5) {
        // A gas giant: bands of latitude, warped by the surface noise into
        // eddies, in its four colors; no ground, no sea
        float lat = vertPos.y / max(1e-6, length(vertPos));
        float warp = (map.x - 0.5) * 0.45 + (map.y - 0.5) * 0.25;
        float b1 = 0.5 + 0.5 * sin(lat * 19.0 + warp * 7.0);
        float b2 = 0.5 + 0.5 * sin(lat * 7.0 + warp * 3.0 + 1.7);
        color = mix(mix(color1, color2, b1), mix(color3, color4, b1), b2);
        color = 1.0 - exp(-pow2(4.0 * color));
        // A hot giant glows of its own heat, brightest in the warm bands
        crack = 0.55 + 0.45 * b1;
    } else {
        // Base terrain color, the high ground toward color3 (an eyeball
        // world's base is its temperate ring, in color3 and color4)
        bool eyeball = style > 1.5;
        color = eyeball ? mix(color3, color4, h1) : mix(color1, color2, h1);
        color = mix(color, color3, highlands * smoothstep(0.55, 0.9, h1));
        color = 1.0 - exp(-pow2(4.0 * color));
        color *= visibility(vertPos, 9, 0.70, h1, 0.002, 2.0);
        color = mix(color, oceanColor, 1.0 - exp(-sqrt(16.0 * max(0.0, h2 - seaLevel))));
        // Polar ice
        // (its edge ragged by the terrain, not a line of latitude)
        float capEdge = 1.0 - iceCaps + ((map.x - 0.5) * 0.5 + (h1 - 0.5) * 0.5) * iceCaps;
        float cap = smoothstep(capEdge, capEdge + 0.06, latitude);
        color = mix(color, vec3(0.85, 0.9, 0.95), cap);
        // An eyeball world: its climate is where its star stands. Scorched
        // desert face-on, ice on the far side, a temperate ring between,
        // the edges ragged with the terrain
        if (eyeball) {
            float s = NL + (h1 - 0.5) * 0.3 + (map.y - 0.5) * 0.15;
            vec3 hot = 1.0 - exp(-pow2(4.0 * mix(color1, color2, h1)));
            color = mix(color, hot, smoothstep(0.3, 0.5, s));
            color = mix(color, vec3(0.85, 0.9, 0.95), 1.0 - smoothstep(-0.16, -0.03, s));
        }
        bool land = h2 <= seaLevel;
        if (glowMode < 0.5) {
            // Lava: the low ground is molten
            crack = 1.0 - smoothstep(0.02, 0.12, h1);
        } else if (glowMode < 1.5) {
            crack = 1.0;
        } else if (glowMode < 2.5) {
            // A city: a grid of blocks by day; by night the districts still
            // powered (big patches), lit block by block
            vec3 cell = floor(vertPos * 140.0);
            color *= 0.8 + 0.25 * noise(cell);
            float district = smoothstep(0.62, 0.7, smoothNoise(vertPos * 7.0 + 3.1));
            float lit = step(0.45, noise(cell + 17.0)) * (0.4 + 0.6 * noise(cell + 5.0));
            crack = land ? district * lit + 0.04 * noise(cell + 9.0) : 0.0;
            nightOnly = 1.0;
        } else if (glowMode < 3.5) {
            // Life: swirls of light in the shallows and over the land
            float swirl = smoothstep(0.55, 0.85, map.y) * (0.6 + 0.4 * smoothNoise(vertPos * 40.0));
            float shore = 1.0 - smoothstep(0.0, 0.08, abs(h2 - seaLevel));
            crack = max(swirl * (land ? 1.0 : 0.5), shore * 0.8);
            nightOnly = 1.0;
        } else {
            // Fissures: the crust broken along long winding lines, and the
            // low ground molten
            float line = 1.0 - smoothstep(0.0, 0.05, abs(map.y - 0.5));
            crack = max(line, 1.0 - smoothstep(0.05, 0.2, h1));
            color *= 1.0 - 0.6 * line;
        }
    }

    // Multi-layer clouds
    float cloudSpeedMod = 0.01;
    float cloud1 = getCloudLayer(vertPos, 0.012, 1.0, time * cloudSpeedMod);
    float cloud2 = getCloudLayer(vertPos, 0.007, 0.85, time * 1.3 * cloudSpeedMod);
    float cloud3 = getCloudLayer(vertPos, 0.003, 0.7, time * 0.7 * cloudSpeedMod);

    float clouds = (1.0 - cloud1) * 0.35 + (1.0 - cloud2) * 0.30 + (1.0 - cloud3) * 0.25;
    clouds = pow(clouds, 1.1);

    // Latitude-based coverage
    float latitudeVariation = smoothstep(0.3, 0.7, abs(vertPos.y));
    clouds = mix(clouds, clouds * 1.2, latitudeVariation * 0.3);

    // Cloud density
    float cloudDensity = smoothstep(0.15, 0.65, clouds);
    cloudDensity = pow(cloudDensity, 0.9);
    // Up to 1 thins the cover; past 1 a haze over the whole planet (Venus)
    cloudDensity *= 0.7 * min(cloudCover, 1.0);
    cloudDensity += max(0.0, cloudCover - 1.0) * 0.35;

    // Cloud shading
    vec3 cloudColor = vec3(0.98, 1.0, 1.02);
    float cloudThickness = cloudDensity * 2.0;
    float cloudShadow = 1.0 - cloudThickness * 0.2;
    cloudShadow = max(0.85, cloudShadow);

    float cloudNL = max(0.0, litNL);
    vec3 cloudLit = cloudColor * (0.8 + 0.5 * cloudNL);

    // Subtle rim lighting
    float fresnel = pow(1.0 - saturate(dot(N, -V)), 4.0);
    cloudLit += vec3(0.2, 0.25, 0.3) * fresnel * cloudDensity * 0.8;

    vec3 ambient = vec3(0.22, 0.25, 0.28);
    cloudLit += ambient;
    // The type's tint last, so the ambient lift does not wash it to white
    cloudLit *= cloudTint;

    // Blend clouds
    float finalCloudAlpha = clamp(cloudDensity * 1.2, 0.0, 0.8);
    color = mix(color * cloudShadow, cloudLit, finalCloudAlpha);

    // A crystal sheen: the colour turns with the angle it is seen at
    if (prism > 0.0) {
        float t = dot(N, -V) * 3.0 + map.y * 2.0;
        vec3 rainbow = 0.5 + 0.5 * cos(6.2832 * (t + vec3(0.0, 0.33, 0.67)));
        color = mix(color, color * (0.4 + 1.2 * rainbow), prism * (1.0 - finalCloudAlpha));
    }

    // Atmosphere
    color *= light;
    // Glints: the sun caught by facets, and a soft highlight where it reflects
    if (sparkle > 0.0) {
        float facing = saturate(dot(reflect(V, N), L));
        float facet = step(0.94, noise(floor(vertPos * 700.0)));
        color += sparkleColor * sparkle * (0.35 * pow(facing, 24.0) + 1.6 * facet * pow(facing, 3.0))
               * saturate(litNL * 4.0) * (1.0 - finalCloudAlpha);
    }
    // What glows of itself shows on the night side too; city lights and
    // life only in the dark
    float dark = mix(1.0, 1.0 - smoothstep(-0.1, 0.25, litNL), nightOnly);
    color += glowColor * glow * crack * dark * (1.0 - finalCloudAlpha * mix(1.0, 0.6, nightOnly));
    vec4 atmo = atmosphereDefault(V, eye - origin, rPlanet, rAtmo, atmoTint);
    color = atmo.xyz + color * (1.0 - atmo.w);

    FRAGMENT_CORRECT_DEPTH;

    setAlbedo(color);
    setAlpha(1.0);
    setDepth();
    setNormal(N);
    setRoughness(1.0);
    setMaterial(Material_NoShade);
}