#ifndef include_planetgen_exotic
#define include_planetgen_exotic

/* -- Planet generator: the exotic worlds ------------------------------------------
   The patterns of the rare planets, for gen/planetbake: `n` the direction on
   the planet, `p` where that is in the noise.

   Usage: #include planetgen/exotic   (after planetgen/noise, planetgen/cells)
----------------------------------------------------------------------------- */

// -- Carbon ----------------------------------------------------------------------

float pgCarbonLand(vec3 p, float landScale) {
  return pgFbm(p * 1.4 * landScale + pgWarp(p * 1.1, 4) * 0.9, 6);
}

// Seams of diamond, long and thin, [0, 1]
float pgCarbonSeam(vec3 p) {
  float line = smoothstep(0.022, 0.003, abs(pgNoise(p * 3.4 + pgWarp(p * 3.0, 6) * 0.9)));
  return line * smoothstep(-0.1, 0.25, pgFbm(p * 2.2 + 8.0, 5));
}

// -- Crystal ---------------------------------------------------------------------

// Where the crystal breaks through the rock, [0, 1]; `extent` how much of it
float pgCrystalField(vec3 p, float extent) {
  return smoothstep(0.02, 0.14, pgFbm(p * 2.0 + pgWarp(p * 1.8, 5), 7) + (extent - 0.5) * 0.3);
}

// The facets of size 1 / `scale`: each a plane of its own tilt, so the
// height's slope is one within it
float pgFacets(vec3 p, float scale, out vec3 id) {
  vec3 center;
  pgCell(p * scale, id, center);
  return dot(center, pgHash3(id + 7.0) * 2.0 - 1.0) / scale;
}

// -- Shattered -------------------------------------------------------------------

// A crust in plates round a wound (`wound` its direction times its radius):
// `plate` the plate's own hash, `gap` 1 in a crack, `rim` along its edges,
// `heat` what glows, `core` 1 in the wound
void pgShatter(vec3 n, vec3 p, float landScale, vec3 wound, out float plate, out float gap,
               out float rim, out float heat, out float core) {
  float radius = max(length(wound), 1e-3);
  float away = acos(clamp(dot(n, wound / radius), -1.0, 1.0)) + pgFbm(p * 4.0, 5) * 0.16;
  float near = smoothstep(1.25, 0.15, away);
  vec3 q = p + pgWarp(p * 1.6, 6) * 0.42;
  vec3 id, center, idFine;
  float edge = pgCellEdge(q * 2.1 * landScale, id, center);
  plate = pgHash(id + 5.0);
  // Some cracks gape, some are closed; the nearer the wound the wider
  float open = smoothstep(-0.17, 0.17, pgFbm(p * 2.3 + 12.0, 5) + near * 0.35);
  float w = 0.004 + (0.010 + 0.050 * near) * open * (0.6 + 0.9 * (pgFbm(p * 6.0 + 3.0, 5) * 0.5 + 0.5));
  gap = smoothstep(w, w * 0.35, edge);
  rim = smoothstep(w * 3.5, w, edge) * (1.0 - gap);
  heat = gap * (0.05 + near * 1.1) * open * (0.7 + 0.9 * pgFbm(p * 12.0, 5));
  // A web of fine cracks close to it
  if (near > 0.3) {
    float edgeFine = pgCellEdge((q + pgWarp(p * 7.0, 4) * 0.05) * 7.0, idFine, center);
    float fine = smoothstep(0.05, 0.01, edgeFine) * smoothstep(0.35, 0.95, near);
    gap = max(gap, fine * 0.8);
    heat += fine * 0.45 * near * near;
  }
  // The wound itself: the mantle bare, slabs of crust adrift on it
  core = smoothstep(radius + 0.06, radius - 0.06, away);
  if (core > 0.0) {
    float slab = smoothstep(0.02, 0.10, pgRidge(p * 9.0 + pgWarp(p * 5.0, 4), 7) - 0.62);
    heat = max(heat * (1.0 - core * 0.8), core * (1.0 - slab) * (0.55 + 0.8 * pgFbm(p * 14.0, 6)));
  }
  heat = clamp(heat, 0.0, 1.0);
}

// -- Living ----------------------------------------------------------------------

// The veins of the one organism: trunks and the fine ones between, [0, 1]
float pgVeins(vec3 p) {
  float trunk = smoothstep(0.05, 0.0, abs(pgNoise(p * 5.0 + pgWarp(p * 3.0, 5) * 0.9)));
  float fine = smoothstep(0.07, 0.0, abs(pgNoise(p * 15.0 + pgWarp(p * 7.0, 4) * 0.8)));
  return max(trunk, fine * 0.55);
}

// -- Ecumenopolis ----------------------------------------------------------------

// Where in the city `p` is: the ids of its district, quarter and block, and
// how far the edges of the first two are (the arteries and the roads)
void pgCity(vec3 p, out vec3 district, out vec3 quarter, out vec3 block, out vec3 inBlock,
            out float artery, out float road) {
  vec3 center;
  float e1 = pgCellEdge(p * 7.0 + pgWarp(p * 2.0, 3) * 0.6, district, center);
  float e2 = pgCellEdge(p * 30.0, quarter, center);
  pgCell(p * 110.0, block, inBlock);
  artery = smoothstep(0.022, 0.006, e1);
  road = smoothstep(0.05, 0.015, e2);
}

// Which districts still live, [0, 1]
float pgCityAlive(vec3 p, vec3 district, float alive) {
  float v = pgFbm(p * 3.0 + pgWarp(p * 2.0, 4) * 0.8 + 6.0, 6) * 0.5 + 0.5 + 0.22 * (pgHash(district) - 0.5);
  return smoothstep(0.84 - 0.6 * alive, 1.18 - 0.6 * alive, v + 0.1);
}

#endif
