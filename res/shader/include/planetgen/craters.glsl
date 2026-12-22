#ifndef include_planetgen_craters
#define include_planetgen_craters

/* -- Planet generator: craters ---------------------------------------------------
   Impact craters at three scales, one at most per noise cell: a bowl with
   a raised rim, a central peak in the big ones, and bright fresh ejecta
   around the young ones. `p` is the seeded noise position.

   Usage: #include planetgen/noise, then #include planetgen/craters
----------------------------------------------------------------------------- */

// One scale of craters, `f` cells across the unit sphere, a crater in
// `density` of them. Adds to `h` (height) and `fresh` (bright ejecta).
void pgCraterLayer(vec3 p, float f, float density, float salt, inout float h, inout float fresh) {
  vec3 cp = p * f;
  vec3 ci = floor(cp);
  vec3 cf = cp - ci;
  float k = pgHash(ci + salt);
  if (k > density) return;
  vec3 c = 0.5 + (vec3(pgHash(ci + salt + 1.0), pgHash(ci + salt + 2.0), pgHash(ci + salt + 3.0)) - 0.5) * 0.4;
  float r = 0.12 + 0.2 * pgHash(ci + salt + 4.0);
  float d = length(cf - c) / r;
  if (d > 1.6) return;
  float depth = 0.6 / f;
  float bowl = -(1.0 - d * d) * step(d, 1.0);
  float rim = exp(-pow((d - 1.0) / 0.18, 2.0)) * 0.35;
  float peak = f < 8.0 ? exp(-pow(d / 0.18, 2.0)) * 0.35 : 0.0;
  h += (bowl + rim + peak) * depth;
  // The youngest fifth throw bright ejecta out to about twice their size
  float young = step(0.8, pgHash(ci + salt + 5.0));
  fresh += young * (1.0 - smoothstep(0.9, 1.6, d)) * (0.6 + 0.4 * step(d, 1.0));
}

// Craters at three scales; `density` 0 none .. 1 saturated
float pgCraters(vec3 p, float density, out float fresh) {
  float h = 0.0;
  fresh = 0.0;
  if (density <= 0.0) return 0.0;
  pgCraterLayer(p, 3.0, density * 0.5, 11.0, h, fresh);
  pgCraterLayer(p, 9.0, density * 0.7, 23.0, h, fresh);
  pgCraterLayer(p, 27.0, density * 0.9, 37.0, h, fresh);
  pgCraterLayer(p, 81.0, density, 51.0, h, fresh);
  return h;
}

#endif
