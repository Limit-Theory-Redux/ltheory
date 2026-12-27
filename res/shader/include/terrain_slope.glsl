#ifndef include_terrain_slope
#define include_terrain_slope

/* -- The ground's slope by the pixel (`PlanetTerrain`) --------------------------------------
   For a pixel of a terrain patch: its ground's normal from the altitudes of its tile round it, through a surface
   smooth across them (quadratic B-splines over 3 x 3 texels). A normal interpolated over the mesh's triangles
   instead turns within single triangles where a ridge is narrower than they are, and its light has their teeth.
   Where the patch morphs into its parent (vertex/terrain) the slope does too, by the same spline over the
   parent's vertices, so a patch and its coarser neighbour are lit alike where they meet.
   What else the tile holds for the ground is found by the pixel as well (`terrainHere`): how hollow the ground is,
   the water over it and the sky it sees. So none of the shading depends on how fine a grid the patch is drawn with.
   Fragment stage, on the terrain's mesh.
----------------------------------------------------------------------------- */

#include terrain_place

// The altitude's rise a vertex along the grid at `g` (vertices), xy, and the altitude, z (planet radii): over the
// patch's own (`step` 1) or its parent's (`step` 2, as its parent's footprint has the ground). w: how hollow the ground
// is, a quarter of its Laplacian over the vertices' spacing in vertices (planet radii; > 0 in hollows, < 0 on crests).
// `water`: x how deep it lies under water (`terrainHere`), y the same with each vertex's kept within `most` of the
// shore's level: where the shore runs, evenly; zw that one's rise a vertex.
vec4 terrainRise(vec2 g, int step, float most, out vec4 water) {
  vec2 at = g / float(step);
  vec2 mid = floor(at + 0.5);
  vec2 f = at - mid;
  // The spline's weights over the three texels each way, and their slopes.
  vec3 wx = vec3(0.5 * pow2(0.5 - f.x), 0.75 - f.x * f.x, 0.5 * pow2(0.5 + f.x));
  vec3 wy = vec3(0.5 * pow2(0.5 - f.y), 0.75 - f.y * f.y, 0.5 * pow2(0.5 + f.y));
  vec3 dx = vec3(f.x - 0.5, -2.0 * f.x, f.x + 0.5), dy = vec3(f.y - 0.5, -2.0 * f.y, f.y + 0.5);
  const vec3 bend = vec3(1.0, -2.0, 1.0);
  vec4 rise = vec4(0.0);
  water = vec4(0.0);
  for (int k = 0; k < 9; ++k) {
    ivec2 o = ivec2(k % 3, k / 3);
    vec2 t = packedAt((ivec2(mid) + o - 1) * step);
    float ground = step == 1 ? t.x : t.x + terrainMorph(t.y), altitude = max(ground, terrainFloor);
    float depth = max(terrainFloor - ground, terrainWaterM(t.y) / drawUser[5].y);
    float near = clamp(depth, -most, most);
    water.xy += wx[o.x] * wy[o.y] * vec2(depth, near);
    water.zw += near / float(step) * vec2(dx[o.x] * wy[o.y], wx[o.x] * dy[o.y]);
    rise += altitude * vec4(dx[o.x] * wy[o.y], wx[o.x] * dy[o.y], wx[o.x] * wy[o.y],
                            0.25 * (bend[o.x] * wy[o.y] + wx[o.x] * bend[o.y]));
  }
  return vec4(rise.xy / float(step), rise.z, rise.w / float(step));
}

// What the tile holds for the ground at `g` over the grid, `morph` of the way to the parent's: x how deep it lies under
// water (planet radii; below 0, how far over it): the sea, from the sea floor the atlas keeps, or a lake or a river
// (gen/terrain_patch); y the sky's share it sees past the terrain round it (gen/terrain_sky). Between three vertices,
// as over a triangle of the patch's own grid.
vec2 terrainHere(vec2 g, float morph) {
  ivec2 ij = ivec2(clamp(floor(g), vec2(0.0), vec2(drawUser[1].z - 1.0)));
  vec2 f = saturate(g - vec2(ij));
  vec3 share = vec3(1.0 - max(f.x, f.y), abs(f.x - f.y), min(f.x, f.y));
  ivec2 corner[3] = ivec2[3](ij, ij + (f.x > f.y ? ivec2(1, 0) : ivec2(0, 1)), ij + ivec2(1));
  vec2 here = vec2(0.0);
  for (int k = 0; k < 3; ++k) {
    vec2 t = packedAt(corner[k]);
    float depth = max(terrainFloor - (t.x + terrainMorph(t.y) * morph), terrainWaterM(t.y) / drawUser[5].y);
    here += share[k] * vec2(depth, terrainSkyShare(t.y));
  }
  return here;
}

// The ground's normal (planet frame) at `g` over the grid, at the camera-relative place `p`, and its `altitude` there
// (planet radii over the sphere). `here`: x how hollow the ground is (its altitude below its neighbours' mean, over their
// spacing: > 0 in hollows, < 0 on crests), yz `terrainHere`'s; w how much
// deeper the water gets by its shore over its run, on a grid too coarse to show what lies there (0 on a finer one).
vec3 terrainNormal(vec2 g, vec3 p, out float altitude, out vec4 here) {
  int face = int(drawUser[4].w);
  float step = drawUser[3].w;
  vec3 look = kTerrainFaceLook[face], up = kTerrainFaceUp[face], right = cross(up, look);
  vec2 xy = drawUser[5].zw + g * step;
  vec3 q = look + xy.x * right - xy.y * up;
  float l = length(q);
  vec3 dir = q / l;
  float morph = saturate((length(p) - drawUser[2].z) / max(drawUser[2].w - drawUser[2].z, 1e-9));
  // (The ground by a shore rises about a fiftieth of its run.)
  float most = 0.02 * step;
  vec4 water = vec4(0.0), coarser;
  vec4 rise = morph < 1.0 ? terrainRise(g, 1, most, water) : vec4(0.0);
  if (morph > 0.0) {
    rise = mix(rise, terrainRise(g, 2, most, coarser), morph);
    water = mix(water, coarser, morph);
  }
  altitude = rise.z;
  here = vec4(rise.w / step, terrainHere(g, morph), 0.0);
  // On a grid too coarse for what lies on a shore, it runs smooth across the triangles as the ground's slope does.
  // Between three vertices it has their teeth.
  float wide = smoothstep(100.0, 400.0, step * drawUser[5].y);
  if (wide > 0.0) {
    float even = water.y + smoothstep(0.5, 1.0, abs(water.y) / most) * (water.x - water.y);
    here.y = mix(here.y, even, wide);
    here.w = wide >= 1.0 ? max(length(water.zw) / step, 1e-6) : 0.0;
  }
  // The ground's run over a vertex along the grid's x (the face's right) and y (down its up).
  vec3 alongX = (right - dir * dot(dir, right)) * (step / l) + dir * rise.x;
  vec3 alongY = (dir * dot(dir, up) - up) * (step / l) + dir * rise.y;
  return normalize(cross(alongY, alongX));
}

#endif
