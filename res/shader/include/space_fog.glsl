#ifndef include_space_fog
#define include_space_fog

/* -- Space fog ------------------------------------------------------------------
   The haze of the original Limit Theory: what is far away sinks into the nebula
   behind it. A thing seen through the haze fades toward the backdrop in its
   direction, softened (a blurred mip of the nebula map): where the nebula is
   dark the haze is dark, where it glows the haze glows, and the backdrop itself
   stays sharp and untouched. Near things stay crisp; at a planet's distance the
   haze takes a good part of it.

   The opaque scene goes through the raymarched version (light/volfog.glsl: the
   medium varies with nebula wisps in world space, and the sun's glow in it is
   shadowed by planets); what is drawn after the composite (planetary rings,
   atmospheres) uses the analytic one here, with the same medium.

   Usage: #include space_fog (needs `envMap` and `irMap`: fragment).
     spaceHaze                  the haze's strength (the setting; 1 = default)
     spaceFogDensity            extinction of the medium per world unit
     spaceBackdropHaze(V)       the veil over the backdrop looking along V
     spaceFogColor(V)           the haze colour in front of something along V (eye to point)
     spaceFog(color, V, dist)   something `dist` world units away, fogged
     spaceFogGlow(V, dist)      the star's light the medium scatters toward the eye over `dist`
----------------------------------------------------------------------------- */

#include gamma

// At the haze's default strength (spaceHaze 1):
const float spaceFogBaseDensity = 1.5e-3; // per world unit: 36 % at 300, 78 % at 1000, capped at spaceFogMax beyond
const float spaceFogBaseMax     = 0.9;    // the most the haze takes: a far planet is mostly veiled, still a shape
const float spaceBaseSkyHaze    = 0.6;    // how much haze lies over the backdrop (softens its wisps, fills its black)
const float spaceHazeLod    = 5.0;     // the nebula map's mip the haze takes its colour from
const float spaceLightTint  = 1.0;     // how far the star's light takes the nebula's hue

// The haze's strength, Settings > Graphics > Space Haze (Renderer:setSpaceHaze,
// the w of the view block's star direction): 0 none, 1 the default, 2 twice as
// dense. The medium thickens with it; how much it can veil and its veil over
// the backdrop grow with it up to the default, then only a little more.
#define spaceHaze (ubo_starDir.w)
#define spaceFogDensity (spaceFogBaseDensity * spaceHaze)
#define spaceFogMax (min(spaceFogBaseMax * spaceHaze, mix(spaceFogBaseMax, 0.97, clamp(spaceHaze - 1.0, 0.0, 1.0))))
#define spaceSkyHaze (spaceBaseSkyHaze * min(spaceHaze, 1.0 + 0.3 * clamp(spaceHaze - 1.0, 0.0, 1.0)))

// The haze: half the backdrop behind it, softened, and half the nebula's light
// from all round (the irradiance map), which the medium scatters too: the gaps
// between the nebula's bright wisps fill with its glow instead of going black.
const float spaceHazeSaturation = 2.2; // the haze is the nebula's colour, deepened

vec3 spaceHazeOf(vec3 V, float lod, float irLod) {
  vec3 h = 0.5 * linear(textureLod(envMap, V, lod).xyz) + 0.5 * linear(textureLod(irMap, V, irLod).xyz);
  float lum = dot(h, vec3(0.2126, 0.7152, 0.0722));
  return max(mix(vec3(lum), h, spaceHazeSaturation), vec3(0.0));
}

// The veil over the backdrop itself: the nebula softened (its wisps soften
// into glow), sharp enough not to look low resolution.
vec3 spaceBackdropHaze(vec3 V) {
  return spaceHazeOf(V, spaceHazeLod, 0.0);
}

// The haze in front of something (a planet, a station, a ring): the medium
// lit by the nebula from all round, so the nebula's overall colour (the mean
// of the irradiance map's coarsest mip over the six axes, the same in every
// direction), leaning a quarter toward the side V looks to. Nothing of the
// shapes behind the object: with them a far planet, mostly veiled, showed the
// nebula's wisps as if see-through.
vec3 spaceFogColor(vec3 V) {
  const float lod = 8.0;
  vec3 mean = (linear(textureLod(irMap, vec3( 1.0, 0.0, 0.0), lod).xyz) + linear(textureLod(irMap, vec3(-1.0, 0.0, 0.0), lod).xyz)
             + linear(textureLod(irMap, vec3(0.0,  1.0, 0.0), lod).xyz) + linear(textureLod(irMap, vec3(0.0, -1.0, 0.0), lod).xyz)
             + linear(textureLod(irMap, vec3(0.0, 0.0,  1.0), lod).xyz) + linear(textureLod(irMap, vec3(0.0, 0.0, -1.0), lod).xyz)) / 6.0;
  vec3 h = mix(mean, linear(textureLod(irMap, V, lod).xyz), 0.25);
  float lum = dot(h, vec3(0.2126, 0.7152, 0.0722));
  return max(mix(vec3(lum), h, spaceHazeSaturation), vec3(0.0));
}

// The colour the star's light takes in the nebula (as in the original game,
// where the whole scene is cast in the nebula's hue): the hue of the nebula's
// overall light (the irradiance map's lowest mip round the star), mixed
// `strength` of the way from white, at the same luminance.
vec3 nebulaLightTint(vec3 toStar, float strength) {
  vec3 neb = linear(textureLod(irMap, toStar, 8.0).xyz) + linear(textureLod(irMap, -toStar, 8.0).xyz);
  float lum = dot(neb, vec3(0.2126, 0.7152, 0.0722));
  vec3 hue = lum > 1e-6 ? min(neb / lum, vec3(4.0)) : vec3(1.0);
  return mix(vec3(1.0), hue, strength);
}

// The depth a quarter-res fog texel centred at `uvc` is computed for: one
// full-res depth pixel (fogDepthPixel of the depth texture's size), read the
// same way by the fog pass and the composite. (The samplers are read in the
// shaders themselves: the engine's sampler rewrite runs before macros expand,
// and naga takes no sampler parameters.)
ivec2 fogDepthPixel(vec2 uvc, ivec2 size) {
  return clamp(ivec2(uvc * vec2(size)), ivec2(0), size - 1);
}
float fogDepthOf(float d) { return d <= 0.0 ? farPlane : min(d, farPlane); }

float spaceFogAmount(float dist) {
  return min(1.0 - exp(-spaceFogDensity * dist), spaceFogMax);
}

// The star's light the medium scatters toward the eye, per unit of the medium
// it crosses, looking along V with the star toward L: Henyey-Greenstein,
// forward (g 0.6: about 10x looking toward the star, 1x at 60 degrees, 0.4x
// sideways, 0.16x away), plus a quarter isotropic (the haze is sunlit from
// every angle), tinted by the nebula round the star. light/volfog gathers it
// along each ray; spaceFogGlow below takes it over a uniform medium.
const float spaceFogGlowStrength = 0.08;

vec3 spaceFogGlowLight(vec3 V, vec3 L, vec3 lightColor) {
  float c = dot(V, L);
  const float g = 0.6;
  float lobe = 0.75 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5) + 0.25;
  vec3 neb = linear(textureLod(envMap, L, spaceHazeLod + 1.0).xyz);
  float lum = dot(neb, vec3(0.2126, 0.7152, 0.0722));
  vec3 tint = lum > 1e-5 ? mix(vec3(1.0), min(neb / lum, vec3(3.0)), 0.95) : vec3(1.0);
  return lightColor * tint * (spaceFogGlowStrength * lobe);
}

// The glow the volumetric pass adds to everything it fogs, over `dist` of a
// uniform medium (without the nebula wisps or the planets' shadows): for what
// is drawn after the composite over a backdrop that already has it (rings), so
// it is not darker than the haze round it. The star's light colour comes from
// the view block (Renderer:setStarLight, set by CelestialLightingSystem): the
// same light as the fog pass's.
#define spaceStarLight (ubo_starLight.xyz)

vec3 spaceFogGlow(vec3 V, float dist) {
  return spaceFogGlowLight(V, normalize(starDir), spaceStarLight) * (1.0 - exp(-spaceFogDensity * dist));
}

vec3 spaceFog(vec3 color, vec3 V, float dist) {
  return mix(color, spaceFogColor(V), spaceFogAmount(dist));
}

#endif
