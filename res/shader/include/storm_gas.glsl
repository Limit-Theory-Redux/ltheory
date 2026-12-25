#ifndef include_storm_gas
#define include_storm_gas

/* -- The ion storms' gas, at a point ----------------------------------------------------
   How much of it there is and what it stops: include/storm has the light it sends. The
   includer declares, before including it, the arrays stormPos, stormX, stormY, stormZ,
   stormSeed and stormLook as include/storm describes them, and the samplers fogNoise and
   stormGas.
----------------------------------------------------------------------------- */

#include space_fog
#include volume
#include storm_clear

const float STORM_SLABS = 4.0;                       // storms in the volume
const vec3 STORM_CELLS = vec3(144.0, 144.0, 96.0);   // texels of one
const float STORM_CORE = 0.14;                       // as gen/storm
const float STORM_PART = 0.30;                       // as gen/storm
const float STORM_HALO = 0.07;                       // in the storm's unit

// Camera-relative p in storm k's box, in its unit from its middle.
vec3 stormLocal(int k, vec3 p) {
  vec3 d = p - stormPos[k].xyz;
  return vec3(dot(d, stormX[k].xyz), dot(d, stormY[k].xyz), dot(d, stormZ[k].xyz)) / stormPos[k].w;
}

// Storm k's gas at u (stormLocal) for a sample `across` wide: x its density, y its cords.
vec2 stormBaked(int k, vec3 u, float across) {
  vec3 h = vec3(stormX[k].w, stormY[k].w, stormZ[k].w);
  vec3 w = u / h * 0.5 + 0.5;
  if (any(lessThan(w, vec3(0.0))) || any(greaterThan(w, vec3(1.0)))) return vec2(0.0);
  float lod = clamp(log2(max(across * STORM_CELLS.x / (2.0 * h.x), 1.0)), 0.0, 3.0);
  // Never across the slab's end: the next one may hold no storm yet, and what its texels are is undefined
  float edge = 0.5 * exp2(ceil(lod)) / STORM_CELLS.z;
  w.z = (stormSeed[k].w + clamp(w.z, edge, 1.0 - edge)) / STORM_SLABS;
  return textureLod(stormGas, w, lod).rg * stormLook[k].x;
}

// The same, softened where the gas is thin: a dense lump stays crisp, and what lies round it, in the
// creases and at the storm's edge, is the gas about STORM_HALO round it spread out, near enough a Gaussian
// (the bake's coarser levels are means, read smoothly between their texels).
vec2 stormSoft(int k, vec3 u, float across) {
  vec2 crisp = stormBaked(k, u, across), halo = stormBaked(k, u, across + STORM_HALO);
  float thin = 1.0 - smoothstep(0.35, 1.25, crisp.x / max(halo.x, 1e-3));
  return mix(crisp, halo, mix(0.08, 0.75, thin));
}

// What is finer than the bake makes of the density at u, about a mean of 1: drawn out along the
// arms as its lumps, each octave fading out as its cells near the sample's width.
float stormFine(int k, vec3 u, float across) {
  if (across > 0.02) return 1.0;
  float a = STORM_PART * (stormLook[k].z * log(length(u.xy) + STORM_CORE) + stormLook[k].w * u.z);
  float c = cos(a), s = sin(a);
  vec3 q = vec3(c * u.x - s * u.y, s * u.x + c * u.y, u.z) + stormSeed[k].xyz;
  float g = 0.0, f = 8.0;
  for (int i = 0; i < 3; i++) {
    float keep = 1.0 - smoothstep(0.04, 0.12, across * f * 0.12);
    if (keep <= 0.0) break;
    // Round lumps again, from the field's own mean; the mean of e^n for a spread s is e^(s^2 / 2)
    float spread = 0.30 * keep;
    g += keep * (noiseAt(q * f, across * f).b - 0.478) * 2.32 - 0.5 * spread * spread;
    f *= 2.07;
  }
  return exp(g);
}

// Storm k's extinction per world unit for gas of density d: of the light seen. What strips its atoms is
// stopped sooner (stormShade), so its lumps have dark sides and yet let the eye in among them.
float stormSigma(int k, float d) { return STORM_CLEAR * stormLook[k].y * d / stormPos[k].w; }

// How much of a storm's light the haze between it and the eye leaves, `t` away: no more is veiled
// than of a surface there.
float stormThroughHaze(float t) { return max(exp(-spaceFogDensity * t), 1.0 - spaceFogMax); }

#endif
