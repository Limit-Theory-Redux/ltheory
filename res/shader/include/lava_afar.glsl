#ifndef include_lava_afar
#define include_lava_afar

#include blackbody
#include lava_field

/* -- A lava world from orbit ----------------------------------------------------
   Its crust, its lava and its vents' fires where a pixel spans hundreds of metres
   and more (include/planet_surface shows the same lava from near). A few small, very
   hot vents give off most of the heat, and black flows lie wide round them, as on Io
   (Veeder et al. 2012). Requires: math.
---------------------------------------------------------------------------------- */

// The smoke its erupting calderas trail over `p` (unit), seen from orbit at time `t`: its density, 0..1. It blows
// downwind as `volcanoWind` has it, widens and breaks up into billows, those a pixel `foot` wide shows.
float lavaSmoke(vec3 p, vec3 so, float seed, float t, float foot) {
  float o = 0.0;
  vec3 at = p * kLavaCalderas + so;
  vec3 first = floor(at) - 1.0;
  for (int i = 0; i < 27; ++i) {
    vec3 c = first + vec3(float(i % 3), float((i / 3) % 3), float(i / 9));
    vec3 own = cellHash(c, 5112u);
    if (own.x >= 0.2) continue;
    vec3 inside = 0.35 + 0.3 * cellHash(c, 5111u);
    bool erupts;
    lavaCaldera(c, own, inside, so, erupts);
    if (!erupts) continue;
    vec3 vent = normalize(c + inside - so);
    vec2 l = volcanoLocal(p, vent);
    float wind = volcanoWind(vent, seed);
    vec2 dir = vec2(cos(wind), sin(wind));
    float x = dot(l, dir), y = dot(l, vec2(-dir.y, dir.x));
    float reach = 0.07 + 0.075 * own.z;
    if (x < -0.004 || x > reach) continue;
    float wide = 0.006 + 0.22 * max(x, 0.0);
    // It wavers as the wind turns.
    y -= 0.25 * wide * gradNoise(vec3(x * 60.0 - t * 0.01, own.yz * 37.0), 5202u);
    vec3 q = vec3(vec2(x - t * 2e-6, y) * 420.0, own.y * 91.0);
    float billows = detailFade(foot, 150.0) * gradNoise(q * 0.36, 5205u)
                  + 0.7 * detailFade(foot, 420.0) * gradNoise(q, 5203u)
                  + 0.45 * detailFade(foot, 1100.0) * gradNoise(q * 2.6, 5204u);
    float body = exp(-1.6 * pow2(y / wide)) * smoothstep(-0.004, 0.002, x) * (1.0 - max(x, 0.0) / reach);
    o = max(o, saturate(body * (1.7 + 1.9 * billows) - 0.15) * (0.55 + 0.45 * own.z));
  }
  return o;
}

// A lava world's crust as orbit shows it.
struct LavaAfar {
  vec3 albedo;
  vec3 slope;  // of the bumps finer than its map, over the surface
  vec3 light;  // its lava's own light, and that light on the ground and in the smoke round it
};

// The crust at `n` (unit), `sd` (radians) off its lava, of height `h` and variation `v`, as a pixel `foot` wide sees
// it: `low`, `high` and `peak` the palette's fresh crust, old ash-covered crust and what its vents breathe out; `heat`
// its hottest lava's temperature; `lit` how far the smoke's glow shows (0..1: from within it, it does not).
LavaAfar lavaAfar(vec3 n, vec3 so, float sd, float h, float v, float foot, vec3 low, vec3 high, vec3 peak,
                  float heat, float lit) {
  LavaAfar o;
  float off = max(sd, 0.0), depth = max(-sd, 0.0);
  // Broken country, of slabs and rubble, between smooth flows; ridges and grain in it at three sizes.
  float country = lavaNoiseD(n * 4.0 + so, 5190u).x + 0.5 * lavaNoiseD(n * 11.0 + so, 5191u).x;
  float rough = smoothstep(-0.2, 0.5, country);
  vec4 a = lavaNoiseD(n * 47.0 + so, 5192u);
  vec4 b = lavaNoiseD(n * 121.0 + 0.35 * a.yzw + so, 5193u);
  vec4 c = lavaNoiseD(n * 290.0 + 0.4 * b.yzw + so, 5194u);
  float fa = detailFade(foot, 47.0), fb = detailFade(foot, 121.0), fc = detailFade(foot, 290.0);
  float grain = 0.5 * fa * a.x + 0.45 * fb * b.x + 0.4 * fc * c.x;
  o.slope = (0.25 + 0.75 * rough) * 0.42 * (0.35 * fa * a.yzw + 0.45 * fb * b.yzw + 0.45 * fc * c.yzw);
  o.slope -= n * dot(o.slope, n);
  // Ash: drawn out in streaks by the wind, thick over old ground, thin over young flows.
  vec3 blown = n + 0.07 * lavaNoiseD(n * 3.0 + so, 5198u).yzw + 0.02 * lavaNoiseD(n * 13.0 + so, 5201u).yzw;
  float streaks = 0.8 * lavaNoiseD(blown * vec3(7.0, 13.0, 7.0) + so, 5199u).x
                + 0.55 * lavaNoiseD(blown * vec3(19.0, 38.0, 19.0) + so, 5200u).x;
  float ash = 0.5 * lavaFlowAge(n, so, foot) + 0.9 * (v - 0.5) + 0.6 * streaks + 0.6 * country + 0.3 * grain;
  float pale = smoothstep(-0.6, 1.0, ash);
  vec3 ground = mix(low, high, pale * pale) * (1.0 + (0.12 + 0.35 * rough) * grain);
  // Fresh flows round the lava, black, in lobes.
  float fresh = exp(-off / 0.02) + 0.5 * exp(-off / 0.06);
  ground = mix(ground, 0.4 * low, saturate(1.4 * fresh - 0.3 + 0.8 * grain + 0.3 * country));
  // Sulphur a way off it, past the ground its heat keeps bare, in crusts and thin films.
  float yellow = exp(-off / 0.028) * smoothstep(0.002, 0.012, off)
               * smoothstep(0.2, 0.8, 0.6 * country + 0.9 * grain + 0.4 * streaks);
  o.albedo = mix(ground, peak, 0.55 * yellow);

  // The lava: a wide sheet of it lies under a black crust, and glows along its shore, in the seams between its plates
  // and where it wells up; a thin stream shows as much cooler as the pixel holds less of it.
  float molten = smoothstep(foot, -foot, sd);
  float hottest = max(heat, 950.0), bright = pow(hottest / kLavaBright, 4.0);
  vec4 t = lavaNoiseD(n * 26.0 + 0.3 * a.yzw + so, 5195u), u = lavaNoiseD(n * 71.0 + 0.25 * b.yzw + so, 5196u);
  float torn = lavaNoiseD(n * 7.0 + so, 5197u).x;
  float busy = smoothstep(-0.35, 0.5, torn + 0.4 * t.x);
  // The two broadest scales of the plates its crust breaks into (include/lava_crust has the finer ones), torn ragged:
  // their seams stand open in some stretches; one finer than the pixel stands by its share of it.
  float seam = 0.0, rafts = 0.0;
  if (molten > 0.0) {
    vec3 torn3 = n + 0.0035 * u.yzw + 0.0008 * fc * c.yzw;
    for (int i = 0; i < 2; ++i) {
      float freq = i == 0 ? 42.0 : 168.0, pixel = foot * freq;
      vec3 q = torn3 * freq + so, across;
      vec3 border = lavaPlateBorder(floor(q), fract(q), n, 5180u + uint(i), across);
      float opens = smoothstep(-0.25, 0.4, (i == 0 ? u.x : c.x) + 0.6 * t.x + 0.4 * busy - 0.1);
      float wide = 0.004 + 0.02 * opens * busy;
      seam = max(seam, (i == 0 ? 1.0 : 0.8) * (0.06 + 0.94 * opens * busy) * saturate(wide / (0.5 * pixel))
                       * (1.0 - smoothstep(wide, wide + pixel, border.x)));
      float seen = 1.0 - smoothstep(0.2, 0.8, pixel);
      rafts = max(rafts, seen * step(border.y, 0.62) * smoothstep(0.03, 0.05 + pixel, border.x));
    }
  }
  float shore = exp(-depth / (0.0002 + 0.6 * foot)) * smoothstep(-0.5, 0.4, t.x + 0.5 * u.x);
  float wells = smoothstep(0.42, 0.7, torn + 0.45 * t.x + 0.4 * u.x + 0.35 * fc * c.x) * (1.0 - 0.9 * rafts);
  // Some stretches of a stream run open, others half under their crust.
  float runs = smoothstep(-0.45, 0.5, torn + 0.5 * t.x + 0.4 * country);
  float bare = saturate(max(max(shore * mix(0.45, 1.0, runs), seam), 0.8 * wells));
  float open = molten * bare;
  float kelvin = hottest * mix(0.72, 1.0, open);
  o.light = open * (10.0 * bright * pow(kelvin / hottest, 4.0) * blackbody(kelvin));
  // The heat that comes through the crust, dull red.
  vec3 red = 0.9 * blackbody(1550.0);
  o.light += molten * (0.05 + 0.10 * smoothstep(-0.3, 0.5, u.x + torn)) * red;
  o.albedo *= 1.0 - 0.8 * molten;
  // Its light on the smoke and the ground round it, red.
  float glow = (0.25 + 0.75 * runs) * (0.7 * exp(-off / 0.0035) + 0.28 * exp(-off / 0.014)) + 0.1 * exp(-off / 0.05);
  o.light += lit * red * glow * (0.16 + 4.0 * o.albedo) * (1.0 - molten);
  // Its vents: white-hot fountains, ragged, in a wide glow of their own smoke.
  vec2 fire = lavaEruption(n, so);
  if (fire.x < 1.0) {
    float strong = 0.15 + 0.85 * fire.y * fire.y;
    float puffs = max(1.0 + 0.9 * a.x + 0.6 * b.x, 0.0);
    float ragged = max(fire.x + 0.012 * a.x + 0.008 * b.x + 0.004 * c.x, 0.0);
    o.light += lit * strong * (blackbody(1.25 * hottest) * 6.0 * exp(-ragged / 0.004)
                               + blackbody(hottest) * 1.5 * puffs * exp(-ragged / 0.014)
                               + blackbody(1550.0) * 1.0 * (0.24 * puffs + 2.0 * o.albedo) * exp(-ragged / 0.045));
  }
  return o;
}

#endif
