#ifndef include_planetgen_cells
#define include_planetgen_cells

/* -- Planet generator cells -----------------------------------------------------
   Space split into cells round scattered points (Voronoi): crust plates,
   crystal facets, city blocks.

   Usage: #include planetgen/cells   (after planetgen/noise)
----------------------------------------------------------------------------- */

// Three hashes of a lattice point, [0, 1] each
vec3 pgHash3(vec3 i) {
  return vec3(pgPcg(uvec3(ivec3(i) + ivec3(4096))) & 0xffffffu) / 16777215.0;
}

// The point of lattice cell `i`, from its corner
vec3 pgCellPoint(vec3 i) {
  return 0.15 + 0.7 * pgHash3(i);
}

// The cell `p` is in: `id` names it (hash it for the cell's own values),
// `center` leads from `p` to its point
void pgCell(vec3 p, out vec3 id, out vec3 center) {
  vec3 i = floor(p), f = fract(p);
  float best = 9.0;
  id = i;
  center = vec3(0.0);
  for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    vec3 g = vec3(x, y, z);
    vec3 r = g + pgCellPoint(i + g) - f;
    float d = dot(r, r);
    if (d < best) { best = d; center = r; id = i + g; }
  }
}

// The same, and how far `p` is from the border with the next cell
float pgCellEdge(vec3 p, out vec3 id, out vec3 center) {
  pgCell(p, id, center);
  vec3 i = floor(p), f = fract(p);
  float edge = 9.0;
  for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    vec3 g = vec3(x, y, z);
    vec3 r = g + pgCellPoint(i + g) - f;
    vec3 apart = r - center;
    float d = dot(apart, apart);
    if (d > 1e-6) edge = min(edge, dot(0.5 * (center + r), apart / sqrt(d)));
  }
  return edge;
}

#endif
