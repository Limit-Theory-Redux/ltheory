#ifndef include_storm
#define include_storm

/* -- The ion storms, at a point ---------------------------------------------------------
   The storms StormVolumes has baked (gen/storm) and the light they send toward the eye,
   for the passes that hold them: light/fog_fill (per froxel) and light/fog_detail (per
   pixel, with the detail finer than the bake).

   A storm is thin charged gas that glows by itself:
   - its atoms glow as they catch electrons again, which goes with the square of the
     density: faint between its fronts, bright in them, whatever lights it from outside;
   - its colour goes with the density, and with how much of the star's light gets there,
     which keeps its sunward side stirred up: thin gas glows in its hottest lines, dense
     and shaded gas in its coolest;
   - the cords its currents run in glow brighter, in the colour of its lightning;
   - a little dust in it takes light away, blue a little more than red, and sends on a
     little of the star's;
   - a discharge lights the gas round its own channel, not the storm.

   The includer declares, before including it (after include/nebula and
   include/dust_cloud): stormCount and the storm arrays below, lightDir, lightColor, and
   the samplers fogNoise and stormGas. A storm's unit is a little less than its radius.

     vec4 stormPos[4]     camera-relative middle, w its unit (world units)
     vec4 stormX[4]       its axes (z the one it turns round), w half its box along each,
     vec4 stormY[4]       in its unit
     vec4 stormZ[4]
     vec4 stormSeed[4]    where in the noise it lies, w its slab in the volume
     vec4 stormLook[4]    x how much of its gas there is now (0..1), y its extinction per
                          unit of density and length, z how far its arms trail, w its twist
     vec4 stormThin[4]    rgb its thin gas's glow, per its unit
     vec4 stormMiddle[4]  rgb the denser gas's
     vec4 stormDense[4]   rgb the densest gas's
     vec4 stormBolt[4]    rgb its lightning
     vec4 stormLit[4]     rgb the gas round its lightning, and its cords' sheaths
     vec4 strikePath[6]   the channel of the discharge that flashes now, camera-relative; w
                          how bright each point of it is
     vec4 strikeLook      x which storm it is in (-1: none), y how far its light reaches
                          (world units)
----------------------------------------------------------------------------- */

const float STORM_SLABS = 4.0;                       // storms in the volume
const vec3 STORM_CELLS = vec3(144.0, 144.0, 96.0);   // texels of one
const float STORM_CORE = 0.14;                       // as gen/storm
const float STORM_DUST = 0.06;                       // how much of its extinction is dust that sends light on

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

// What is finer than the bake makes of the density at u, about a mean of 1: drawn out along the
// arms as the rest, each octave fading out as its cells near the sample's width.
float stormFine(int k, vec3 u, float across) {
  if (across > 0.02) return 1.0;
  float a = stormLook[k].z * log(length(u.xy) + STORM_CORE) + stormLook[k].w * u.z;
  float c = cos(a), s = sin(a);
  vec3 q = vec3(c * u.x - s * u.y, s * u.x + c * u.y, u.z) + stormSeed[k].xyz;
  float g = 0.0, f = 8.0;
  for (int i = 0; i < 3; i++) {
    float keep = 1.0 - smoothstep(0.04, 0.12, across * f * 0.12);
    if (keep <= 0.0) break;
    vec4 t = noiseAt(q * f, across * f);
    // From the field's own mean; the mean of e^n for a spread s is e^(s^2 / 2)
    float spread = 0.4 * keep;
    g += keep * ((i & 1) == 1 ? t.a - 0.512 : t.r - 0.499) * 3.4 - 0.5 * spread * spread;
    f *= 2.07;
  }
  return exp(g);
}

// How much gas lies between u and the star, as a sum of density: one look near it and one far.
float stormShade(int k, vec3 u) {
  vec3 L = vec3(dot(lightDir, stormX[k].xyz), dot(lightDir, stormY[k].xyz), dot(lightDir, stormZ[k].xyz));
  return 0.22 * stormBaked(k, u + L * 0.11, 0.11).x + 0.5 * stormBaked(k, u + L * 0.47, 0.3).x;
}

// How strongly the discharge that flashes now lights the gas of storm k at camera-relative p.
float stormFlash(int k, vec3 p) {
  if (int(strikeLook.x) != k) return 0.0;
  float best = 0.0;
  for (int i = 0; i < 5; i++) {
    vec3 a = strikePath[i].xyz, d = strikePath[i + 1].xyz - a;
    float s = clamp(dot(p - a, d) / max(dot(d, d), 1e-12), 0.0, 1.0);
    float x = length(p - a - d * s) / strikeLook.y;
    best = max(best, mix(strikePath[i].w, strikePath[i + 1].w, s) * exp(-x) / (x * x + 0.0625));
  }
  return best;
}

/* The light storm k's gas of density d and cords q sends toward the eye, per world unit, with
   `shade` (stormShade) and `flash` (stormFlash) there, seen along V under the star's light `sun` (0
   in a shadow). */
vec3 stormGlow(int k, float d, float q, float shade, float flash, vec3 V, vec3 sun) {
  float tau = stormLook[k].y * shade;
  float open = exp(-0.9 * tau);
  float h = clamp(0.5 + 0.32 * log2(max(d, 1e-3) * 0.6) - 0.22 * (open - 0.4), 0.0, 1.0);
  vec3 glow = h < 0.5 ? mix(stormThin[k].rgb, stormMiddle[k].rgb, h * 2.0)
                      : mix(stormMiddle[k].rgb, stormDense[k].rgb, h * 2.0 - 1.0);
  glow *= (0.35 + 0.9 * open) * min(d * d, 14.0) / (1.0 + 0.12 * d);
  glow += mix(stormLit[k].rgb, stormBolt[k].rgb, min(q * 0.7, 0.8)) * (q * (0.4 + 0.6 * min(d, 1.0)));
  float star = exp(-tau);
  glow += dustGrain * sun * (0.25 * STORM_DUST * stormLook[k].y * d
                             * (min(dustPhase(dot(V, lightDir), 0.6), 6.0) * star + 0.2 * (1.0 - star)));
  glow += mix(stormLit[k].rgb, stormBolt[k].rgb, 0.25) * (flash * d);
  return glow / stormPos[k].w;
}

// Storm k's extinction per world unit for gas of density d.
float stormSigma(int k, float d) { return stormLook[k].y * d / stormPos[k].w; }

// How much of a storm's light the haze between it and the eye leaves, `t` away: no more is veiled
// than of a surface there.
float stormThroughHaze(float t) { return max(exp(-spaceFogDensity * t), 1.0 - spaceFogMax); }

const vec3 stormStops = vec3(0.86, 1.0, 1.16);   // extinction in red, green and blue

#endif
