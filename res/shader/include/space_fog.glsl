#ifndef include_space_fog
#define include_space_fog

/* -- Space fog ------------------------------------------------------------------
   The haze of the original Limit Theory: what is far away sinks into the nebula
   behind it. A thing seen through the haze fades toward the backdrop in its
   direction, softened (a blurred mip of the nebula map): where the nebula is
   dark the haze is dark, where it glows the haze glows, and the backdrop itself
   stays sharp and untouched. Near things stay crisp; at a planet's distance the
   haze takes a good part of it.

   The medium is lit and laid on everything in one place: the froxel grid
   (light/fog_fill and light/fog_integrate fill it, include/fog reads it at a
   fragment's depth). This file holds the haze's constants and colours they share.

   Usage: #include space_fog (needs `envMap` and `irMap`: fragment).
     spaceHaze                  the haze's strength (the setting; 1 = default)
     spaceFogDensity            extinction of the medium per world unit
     spaceFogMax                the most of a thing the haze can hide
     spaceBodyFog(f, d)         the fog f in front of a planet or moon d away, which the haze veils less
     spaceBackdropHaze(V)       the veil over the backdrop looking along V
     spaceFogColor(V)           the haze colour in front of something along V (eye to point)
     spaceFogGlowLight(V, L, c) the star's light the medium scatters toward the eye, per unit of it
----------------------------------------------------------------------------- */

#include gamma
#include sky_lod

// At the haze's default strength (spaceHaze 1):
const float spaceFogBaseDensity = 0.8e-3; // per world unit: 21 % at 300, 55 % at 1000, capped at spaceFogMax beyond
const float spaceFogBaseMax     = 0.9;    // the most the haze takes: a far planet is mostly veiled, still a shape
const float spaceBaseSkyHaze    = 0.3;    // how much haze lies over the backdrop (softens its wisps; its black stays dark)
const float spaceBodyFogMax = 0.5;     // the most of a planet or moon the haze takes: it stands out from the sky
const float spaceHazeLod    = 5.0;     // the nebula map's mip the haze takes its colour from
const float spaceLightTint  = 1.0;     // how far the star's light takes the nebula's hue in the haze and the dust
const float surfaceLightTint = 0.2;    // ..and on hulls and rocks: their own colours lead, as under a real star

// The haze's strength, Settings > Graphics > Space Haze (Renderer:setSpaceHaze,
// the w of the view block's star direction): 0 none, 1 the default, 2 twice as
// dense. The medium thickens with it; how much it can veil and its veil over
// the backdrop grow with it up to the default, then only a little more.
#define spaceHaze (ubo_starDir.w)
#define spaceFogDensity (spaceFogBaseDensity * spaceHaze)
float spaceFogMaxAt(float strength) {
  return min(spaceFogBaseMax * strength, mix(spaceFogBaseMax, 0.97, clamp(strength - 1.0, 0.0, 1.0)));
}
#define spaceFogMax (spaceFogMaxAt(spaceHaze))
float spaceSkyHazeAt(float strength) {
  return spaceBaseSkyHaze * min(strength, 1.0 + 0.3 * clamp(strength - 1.0, 0.0, 1.0));
}
#define spaceSkyHaze (spaceSkyHazeAt(spaceHaze))

// The fog `f` (include/fog: rgb the light in front, a how much shows through) in front of a planet or moon `dist`
// from the eye. A planet is thousands of units away even when it fills much of the view, and its dark side has
// little light of its own: veiled as other things, it takes the sky's colour and looks see-through. The haze's
// share is eased to spaceBodyFogMax, with the light it adds; what dust and storms in front take stays.
vec4 spaceBodyFog(vec4 f, float dist) {
  float haze = max(exp(-spaceFogDensity * dist), 1.0 - spaceFogMax); // how much the haze alone lets through
  if (haze >= 1.0 - spaceBodyFogMax) return f;
  float a = min(f.a * (1.0 - spaceBodyFogMax) / haze, 1.0);
  return vec4(f.rgb * (1.0 - a) / max(1.0 - f.a, 1e-5), a);
}

// The haze: half the backdrop behind it, softened, and half the nebula's light
// from all round (the irradiance map), which the medium scatters too: the gaps
// between the nebula's bright wisps fill with its glow instead of going black.
const float spaceHazeSaturation = 2.2; // the haze is the nebula's colour, deepened

// The haze's colour of the light `h`.
vec3 spaceHazeColour(vec3 h) {
  float lum = dot(h, vec3(0.2126, 0.7152, 0.0722));
  return max(mix(vec3(lum), h, spaceHazeSaturation), vec3(0.0));
}

// The light the haze is made of along V, as the sky's maps hold it.
vec3 spaceHazeLight(vec3 V, float lod, float irLod) {
  return 0.5 * linear(textureLod(envMap, V, skyLod(lod)).xyz) + 0.5 * linear(textureLod(irMap, V, irLod).xyz);
}

vec3 spaceHazeOf(vec3 V, float lod, float irLod) {
  return spaceHazeColour(spaceHazeLight(V, lod, irLod) * skyBrightness);
}

// The veil over the backdrop itself: the nebula softened (its wisps soften
// into glow), sharp enough not to look low resolution.
vec3 spaceBackdropHaze(vec3 V) {
  return spaceHazeOf(V, spaceHazeLod, 0.0);
}

// The haze in front of something (a planet, a station, a ring): the medium
// lit by the nebula from all round, so the nebula's overall colour (the mean
// of the irradiance map's coarsest mip over the six axes, the same in every
// direction), leaning a quarter toward the side V looks to: a gradient across
// the six axes, smooth in every direction. Nothing of the shapes behind the
// object: with them (even the few texels of a coarse mip) a far planet, mostly
// veiled, showed the nebula's bright places as if see-through.
vec3 spaceFogLight(vec3 V) {
  const float lod = 8.0;
  vec3 xp = linear(textureLod(irMap, vec3(1.0, 0.0, 0.0), lod).xyz);
  vec3 xn = linear(textureLod(irMap, vec3(-1.0, 0.0, 0.0), lod).xyz);
  vec3 yp = linear(textureLod(irMap, vec3(0.0, 1.0, 0.0), lod).xyz);
  vec3 yn = linear(textureLod(irMap, vec3(0.0, -1.0, 0.0), lod).xyz);
  vec3 zp = linear(textureLod(irMap, vec3(0.0, 0.0, 1.0), lod).xyz);
  vec3 zn = linear(textureLod(irMap, vec3(0.0, 0.0, -1.0), lod).xyz);
  vec3 mean = (xp + xn + yp + yn + zp + zn) / 6.0;
  return mean + 0.25 * 0.5 * ((xp - xn) * V.x + (yp - yn) * V.y + (zp - zn) * V.z);
}

vec3 spaceFogColor(vec3 V) {
  return spaceHazeColour(spaceFogLight(V) * skyBrightness);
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

// The depth a quarter-res texel centred at `uvc` is computed for: one
// full-res depth pixel (fogDepthPixel of the depth texture's size), read the
// same way by the pass that makes it (light/ssao) and the ones that upsample it. A texel of an even scale has its
// centre on the corner of four of them: a quarter of a pixel further on, rounding can't have the passes read different
// ones (a texel of a hull taken for one of the sky beside it). (The samplers are read in the
// shaders themselves: the engine's sampler rewrite runs before macros expand,
// and naga takes no sampler parameters.)
ivec2 fogDepthPixel(vec2 uvc, ivec2 size) {
  return clamp(ivec2(uvc * vec2(size) + 0.25), ivec2(0), size - 1);
}
float fogDepthOf(float d) { return d <= 0.0 ? farPlane : min(d, farPlane); }

// The nebulae's detail before the backdrop along V (light/fog_detail) with the backdrop's own terms. `sky` is
// light/fog_integrate's outSky there: the backdrop is the nebula itself, so the nebula's colour the haze added comes off
// again, and only what is not haze hides it.
vec4 fogBackdropDetail(vec4 detail, vec2 sky, vec3 V) {
  return vec4(detail.rgb - spaceFogColor(V) * sky.x, detail.a * sky.y);
}

// The star's light the medium scatters toward the eye, per unit of the medium
// it crosses, looking along V with the star toward L: Henyey-Greenstein,
// forward (g 0.6: about 10x looking toward the star, 1x at 60 degrees, 0.4x
// sideways, 0.16x away), plus a quarter isotropic (the haze is sunlit from
// every angle), tinted by the nebula round the star. light/fog_integrate
// gathers it along each view ray.
const float spaceFogGlowStrength = 0.05;
const float spaceFogGlowG = 0.6;

// The hue the star's light takes in the haze (the nebula round the star).
vec3 spaceFogGlowTint(vec3 L) {
  vec3 neb = linear(textureLod(envMap, L, skyLod(spaceHazeLod + 1.0)).xyz);
  float lum = dot(neb, vec3(0.2126, 0.7152, 0.0722));
  return lum > 1e-5 ? mix(vec3(1.0), min(neb / lum, vec3(3.0)), 0.95) : vec3(1.0);
}

vec3 spaceFogGlowLight(vec3 V, vec3 L, vec3 lightColor) {
  float c = dot(V, L);
  const float g = spaceFogGlowG;
  float lobe = 0.75 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5) + 0.25;
  return lightColor * spaceFogGlowTint(L) * (spaceFogGlowStrength * lobe);
}

// The haze's glow seen from a surface facing N, all round it: the light that
// falls on the surface (its irradiance over pi, as the lighting passes count
// light). A surface in the sunlit haze sees it glow from every side, brightest
// toward the star, so even its side turned from the star is lit, dimly. The
// glow's brightness by direction is the lobe above (a Henyey-Greenstein lobe of
// mean 1, its Legendre terms (2l + 1) g^l, three quarters of it, plus a quarter
// even); lit onto a surface (the clamped cosine's terms over pi are 1, 2/3, 1/4
// for l 0..2; past 1 the odd ones are 0 and the even ones small) it is
// 1 + 1.5 g mu + (15/32) g^2 (3 mu^2 - 1) with mu = N.L: about 2.2 toward the
// star, 0.83 sideways and 0.44 turned away at g 0.6. Scaled by how much of the
// view the haze fills out to the far plane (all of it at the default strength).
vec3 spaceFogGlowAmbient(vec3 N, vec3 L, vec3 lightColor) {
  const float g = spaceFogGlowG;
  float mu = dot(N, L);
  float shape = 1.0 + 1.5 * g * mu + (15.0 / 32.0) * g * g * (3.0 * mu * mu - 1.0);
  float filled = 1.0 - exp(-spaceFogDensity * farPlane);
  return lightColor * spaceFogGlowTint(L) * (spaceFogGlowStrength * max(shape, 0.0) * filled);
}

#endif
