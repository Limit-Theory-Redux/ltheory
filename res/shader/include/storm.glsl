#ifndef include_storm
#define include_storm

/* -- The ion storms, at a point ---------------------------------------------------------
   The storms StormVolumes has baked (gen/storm) and the light they send toward the eye,
   for the passes that hold them: light/fog_fill (per froxel) and light/fog_detail (per
   pixel, with the detail finer than the bake).

   A storm is thin charged gas that glows by itself:
   - its atoms glow as they catch electrons again, which goes with the square of the
     density in thin gas. In a dense lump it goes with the starlight that gets there to
     strip them again, so a lump glows in a skin on the side of the star, and what lies
     behind the skin is dim and hides what is behind it;
   - its colour goes with the density, and with how much of the star's light gets there:
     thin gas glows in its hottest lines, dense and shaded gas in its coolest;
   - the cords its currents run in glow brighter, in the colour of its lightning;
   - a little dust in it takes light away, blue a little more than red, and sends on a
     little of the star's;
   - a discharge lights the gas round its own channel, not the storm. It comes and goes too fast to
     be blended over the frames, so it is not in `stormGlow`: light/fog_strike and
     light/fog_segment add it.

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
----------------------------------------------------------------------------- */

#include storm_gas

const float STORM_DUST = 0.07;                       // how much of its extinction is dust that sends light on

// How much gas lies between u and the star, as a sum of density: a look just off it, for
// the skin of the lump it lies in, one past the lump and one far.
float stormShade(int k, vec3 u) {
  vec3 L = vec3(dot(lightDir, stormX[k].xyz), dot(lightDir, stormY[k].xyz), dot(lightDir, stormZ[k].xyz));
  return 0.07 * stormBaked(k, u + L * 0.035, 0.02).x + 0.17 * stormBaked(k, u + L * 0.13, 0.09).x
       + 0.45 * stormBaked(k, u + L * 0.47, 0.3).x;
}

/* The light storm k's gas at u (stormLocal) of density d and cords q sends toward the eye, per world unit, with
   `shade` (stormShade) there, seen along V under the star's light `sun` (0 in a shadow). */
vec3 stormGlow(int k, vec3 u, float d, float q, float shade, vec3 V, vec3 sun) {
  float tau = stormLook[k].y * shade;
  float open = exp(-0.9 * tau);
  // Not every part of it is as hot: broad regions glow more in one colour or the other
  vec3 s = stormSeed[k].xyz;
  float region = sin(u.x * 2.3 + s.x + 1.4 * sin(u.y * 2.9 + s.y)) * sin(u.z * 2.6 + s.z + 1.2 * sin(u.x * 2.1 + s.y));
  float h = clamp(0.42 + 0.30 * log2(max(d, 1e-3) * 0.6) - 0.30 * (open - 0.4) + 0.26 * region, 0.0, 1.0);
  vec3 glow = h < 0.5 ? mix(stormThin[k].rgb, stormMiddle[k].rgb, h * 2.0)
                      : mix(stormMiddle[k].rgb, stormDense[k].rgb, h * 2.0 - 1.0);
  glow *= (0.13 + 3.3 * exp(-1.7 * tau)) * min(d * d, 1.6 * d + 0.4);
  glow += mix(stormLit[k].rgb, stormBolt[k].rgb, min(q * 0.7, 0.8)) * (q * (0.4 + 0.6 * min(d, 1.0)));
  float star = exp(-tau);
  // Looking toward the star its thin edges shine: their dust sends its light on
  glow += dustGrain * sun * (0.25 * STORM_DUST * stormLook[k].y * d
                             * (min(dustPhase(dot(V, lightDir), 0.6), 6.0) * star + 0.2 * (1.0 - star)));
  return glow / stormPos[k].w;
}

const vec3 stormStops = vec3(0.86, 1.0, 1.16);   // extinction in red, green and blue

#endif
