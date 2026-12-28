#ifndef include_space_fog
#define include_space_fog

/* -- Space fog ------------------------------------------------------------------
   Thin gas fills a star system, in banks with clear space between. The star lights it: it glows
   toward the star and is dark away from it, a bank is bright on its sunlit side and dark
   behind, and bodies cast their shadows through it. It hides a share of whatever lies behind it, the sky
   too. What is a few kilometres away stays crisp, over the next hundreds of kilometres
   things take on a little of it (so a field of rocks or a fleet has depth), and at a
   planet's distance it takes a good part.

   The medium is lit and laid on everything in one place: the froxel grid
   (light/fog_fill and light/fog_integrate fill it, include/fog reads it at a
   fragment's depth). This file holds the haze's constants and colours they share.

   Usage: #include space_fog (needs `envMap` and `irMap`: fragment).
     (its strength and how it thickens with distance: include/haze_depth)
     spaceBodyFog(f, d)         the fog f in front of a planet or moon d away, which the haze veils less
     spaceVeil(V, sky)          the haze before something far away along V, without the star's glow
     spaceFogColor(V)           the haze colour in front of something along V (eye to point)
     spaceFogGlowLight(V, L, c) the star's light the medium scatters toward the eye, per unit of it
----------------------------------------------------------------------------- */

#include gamma
#include sky_lod
#include haze_depth

// At the haze's default strength (spaceHaze 1):
// The most of a planet or moon the haze takes, by its strength: a planet stands out from the sky.
#define spaceBodyFogMax (0.3 * min(spaceHaze, 1.0) + 0.15 * clamp(spaceHaze - 1.0, 0.0, 1.0))
const float spaceHazeLod    = 5.0;     // the nebula map's mip the star's glow takes its hue from
const float spaceLightTint  = 1.0;     // how far the star's light takes the nebula's hue in the haze and the dust
const float surfaceLightTint = 0.2;    // ..and on hulls and rocks: their own colours lead, as under a real star

// The fog `f` (include/fog: rgb the light in front, a how much shows through) in front of a planet or moon `dist`
// from the eye. A planet is thousands of units away even when it fills much of the view, and its dark side has
// little light of its own: veiled as other things, it takes the sky's colour and looks see-through. The haze's
// share is eased to spaceBodyFogMax, with the light it adds; what dust and storms in front take stays. Close to one
// its ground is as clear as its air leaves it: the haze's near part (spaceNearDepth) is not laid on it.
vec4 spaceBodyFog(vec4 f, float dist) {
  float far = max(exp(-spaceFogDensity * dist), 1.0 - spaceFogMax);
  float a = min(f.a * max(far, 1.0 - spaceBodyFogMax) / spaceHazeThrough(dist), 1.0);
  return vec4(f.rgb * (1.0 - a) / max(1.0 - f.a, 1e-5), a);
}

// How much brighter the medium itself is seen than what its light does to surfaces, and what it keeps of the
// nebula's light from all round: lit by the star first, so it is bright toward it and dark away from it.
const float spaceFogStarShare = 1.7;
const float spaceFogSkyShare = 0.3;
const float spaceHazeSaturation = 2.2; // the haze is the nebula's colour, deepened

// The haze's colour of the light `h`.
vec3 spaceHazeColour(vec3 h) {
  float lum = dot(h, vec3(0.2126, 0.7152, 0.0722));
  return max(mix(vec3(lum), h, spaceHazeSaturation), vec3(0.0));
}

// The haze in front of something (a planet, a station, a ring): the medium
// lit by the nebula from all round, so the nebula's overall colour (the mean
// of the irradiance map's coarsest mip over the six axes), leaning
// spaceFogLean toward what the sky is like on the side V looks to: the six
// axes blended by the direction, smooth everywhere, so far things sink into a
// bright sky as into a dark one. Nothing of the shapes behind the
// object: with them (even the few texels of a coarse mip) a far planet, mostly
// veiled, showed the nebula's bright places as if see-through.
const float spaceFogLean = 0.8;
vec3 spaceFogLight(vec3 V) {
  const float lod = 8.0;
  vec3 xp = linear(textureLod(irMap, vec3(1.0, 0.0, 0.0), lod).xyz);
  vec3 xn = linear(textureLod(irMap, vec3(-1.0, 0.0, 0.0), lod).xyz);
  vec3 yp = linear(textureLod(irMap, vec3(0.0, 1.0, 0.0), lod).xyz);
  vec3 yn = linear(textureLod(irMap, vec3(0.0, -1.0, 0.0), lod).xyz);
  vec3 zp = linear(textureLod(irMap, vec3(0.0, 0.0, 1.0), lod).xyz);
  vec3 zn = linear(textureLod(irMap, vec3(0.0, 0.0, -1.0), lod).xyz);
  vec3 mean = (xp + xn + yp + yn + zp + zn) / 6.0;
  vec3 w = V * V;
  vec3 side = w.x * (V.x > 0.0 ? xp : xn) + w.y * (V.y > 0.0 ? yp : yn) + w.z * (V.z > 0.0 ? zp : zn);
  return mix(mean, side, spaceFogLean);
}

vec3 spaceFogColor(vec3 V) {
  return spaceHazeColour(spaceFogLight(V) * skyBrightness);
}

// What the haze is before something far away along V, without the star's glow in it, where the froxel grid is not
// at hand; `sky` is what the sky's maps are times.
vec3 spaceVeil(vec3 V, float sky) {
  return spaceFogSkyShare * spaceHazeColour(spaceFogLight(V) * sky);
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

// The star's light the medium scatters toward the eye, per unit of the medium
// it crosses, looking along V with the star toward L: Henyey-Greenstein,
// forward (g 0.6: about 10x looking toward the star, 1x at 60 degrees, 0.4x
// sideways, 0.16x away), plus a small part alike every way (the haze is sunlit from
// every angle), tinted by the nebula round the star. light/fog_integrate
// gathers it along each view ray.
const float spaceFogGlowStrength = 0.05;
const float spaceFogGlowG = 0.6;

// The star's own colour, of luminance 1.
vec3 starHue() { return ubo_starLight.xyz / max(dot(ubo_starLight.xyz, vec3(0.2126, 0.7152, 0.0722)), 1e-4); }

// The sky's gas `sky` (its light along V) as the star lights it: brighter round the star and dim away from it, and
// with more between its bright banks and its dark lanes than it was baked with. The sky lies infinitely far off, so
// the star stands before another part of it wherever the eye goes, and its light goes with it. `look` and `star` are the
// config's (Config.render.spaceLight.sky, RenderCoreSystem:skyLook):
//   look  x how far apart its bright and dark parts are drawn (a power), y the darkest one gets, times its own
//         light, z the most light any of it has (it eases there: lit gas never blows out), w how much deeper the bright ones' colour is
//   star  x its light all over, y how much more round the star, z how fast that falls off, w how much of the star's
//         own colour it takes close round it
vec3 spaceSkyLit(vec3 sky, vec3 V, vec4 look, vec4 star) {
  const vec3 luma = vec3(0.2126, 0.7152, 0.0722);
  float usual = dot(linear(textureLod(irMap, V, 8.0).xyz), luma) * skyBrightness;
  float l = max(dot(sky, luma), 1e-6), of = l / max(usual, 1e-6);
  float relief = max(pow(of, look.x), look.y);
  // Bright gas glows deeper in its own hue, as a picture of a nebula shows it
  sky = max(mix(vec3(l), sky, 1.0 + look.w * smoothstep(0.6, 2.0, of)), vec3(0.0));
  // Close round the star the gas shows the star's own colour, not its own
  float near = 1.0 - dot(V, starDir);
  sky = mix(sky, starHue() * dot(sky, luma), star.w * exp(-90.0 * near));
  float gain = relief * (star.x + star.y * exp(-star.z * near));
  return sky * (gain / (1.0 + gain * l / (look.z * max(skyBrightness, 1e-3))));
}

// The hue the star's light takes in the haze (the nebula round the star).
vec3 spaceFogGlowTint(vec3 L) {
  vec3 neb = linear(textureLod(envMap, L, skyLod(spaceHazeLod + 1.0)).xyz);
  float lum = dot(neb, vec3(0.2126, 0.7152, 0.0722));
  return lum > 1e-5 ? mix(vec3(1.0), min(neb / lum, vec3(3.0)), 0.95) : vec3(1.0);
}

// Henyey-Greenstein's lobe, of mean 1: how much is scattered at an angle of cosine `c` off the light's way.
float spaceFogLobe(float g, float c) {
  return (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5);
}

vec3 spaceFogGlowLight(vec3 V, vec3 L, vec3 lightColor) {
  float c = dot(V, L);
  // Round the star its own colour, whatever gas it stands in; further off the nebula's, ever deeper
  vec3 hue = spaceFogGlowTint(L), deep = hue * hue;
  deep /= max(dot(deep, vec3(0.2126, 0.7152, 0.0722)), 1e-4);
  vec3 lobe = 0.045 * spaceFogLobe(0.9, c) * mix(vec3(1.0), hue, 0.12)
    + (0.028 * spaceFogLobe(0.6, c) + 0.008)
      * mix(vec3(1.0), mix(hue, min(deep, vec3(5.0)), 0.5), 1.0 - exp(-40.0 * (1.0 - c)));
  return lightColor * lobe * (spaceFogStarShare * spaceFogGlowStrength);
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
