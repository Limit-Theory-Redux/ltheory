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
// Samples the nearest 2x2x2 lattice cells: centers lie in [0.3, 0.7]^3 and
// footprints reach at most 1.6 * 0.32 = 0.512 < 0.8 cell units, so no other
// cell can contribute across any cell face or midpoint.
void pgCraterLayer(vec3 p, float f, float density, float salt, inout float h, inout float fresh) {
  vec3 cp = p * f;
  vec3 base = floor(cp - 0.5);
  float depth = 0.6 / f;
  for (int dz = 0; dz <= 1; dz++) {
    for (int dy = 0; dy <= 1; dy++) {
      for (int dx = 0; dx <= 1; dx++) {
        vec3 ci = base + vec3(dx, dy, dz);
        float k = pgHash(ci + salt);
        if (k > density) continue;
        vec3 c = 0.5 + (vec3(pgHash(ci + salt + 1.0), pgHash(ci + salt + 2.0), pgHash(ci + salt + 3.0)) - 0.5) * 0.4;
        float r = 0.12 + 0.2 * pgHash(ci + salt + 4.0);
        float d = length(cp - (ci + c)) / r;
        if (d > 1.6) continue;
        float taper = 1.0 - smoothstep(1.3, 1.6, d);
        float bowl = -(1.0 - d * d) * step(d, 1.0);
        float rd = (d - 1.0) / 0.18;
        float rim = exp(-rd * rd) * 0.35 * taper;
        float pd = d / 0.18;
        float peak = f < 8.0 ? exp(-pd * pd) * 0.35 * taper : 0.0;
        h += (bowl + rim + peak) * depth;
        // The youngest fifth throw bright ejecta out to about twice their size
        float young = step(0.8, pgHash(ci + salt + 5.0));
        fresh += young * (1.0 - smoothstep(0.9, 1.6, d)) * (0.6 + 0.4 * step(d, 1.0));
      }
    }
  }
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
