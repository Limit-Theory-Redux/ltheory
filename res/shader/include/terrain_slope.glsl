#ifndef include_terrain_slope
#define include_terrain_slope

/* -- The ground's slope by the pixel (`PlanetTerrain`) --------------------------------------
   For a pixel of a terrain patch: its ground's normal from the altitudes of its tile round it, through a surface
   smooth across them (quadratic B-splines over 3 x 3 texels). A normal interpolated over the mesh's triangles
   instead turns within single triangles where a ridge is narrower than they are, and its light has their teeth.
   Where the patch morphs into its parent (vertex/terrain) the slope does too, by the same spline over the
   parent's vertices, so a patch and its coarser neighbour are lit alike where they meet.
   Fragment stage, on the terrain's mesh.
----------------------------------------------------------------------------- */

#include terrain_place

// The altitude's rise a vertex along the grid at `g` (vertices), xy, and the altitude, z (planet radii): over the
// patch's own (`step` 1) or its parent's (`step` 2, as its parent's footprint has the ground).
vec3 terrainRise(vec2 g, int step) {
  vec2 at = g / float(step);
  vec2 mid = floor(at + 0.5);
  vec2 f = at - mid;
  // The spline's weights over the three texels each way, and their slopes.
  vec3 wx = vec3(0.5 * pow2(0.5 - f.x), 0.75 - f.x * f.x, 0.5 * pow2(0.5 + f.x));
  vec3 wy = vec3(0.5 * pow2(0.5 - f.y), 0.75 - f.y * f.y, 0.5 * pow2(0.5 + f.y));
  vec3 dx = vec3(f.x - 0.5, -2.0 * f.x, f.x + 0.5), dy = vec3(f.y - 0.5, -2.0 * f.y, f.y + 0.5);
  vec3 rise = vec3(0.0);
  for (int k = 0; k < 9; ++k) {
    ivec2 o = ivec2(k % 3, k / 3);
    vec2 t = texelAt((ivec2(mid) + o - 1) * step);
    float altitude = max(step == 1 ? t.x : t.x + t.y, terrainFloor);
    rise += altitude * vec3(dx[o.x] * wy[o.y], wx[o.x] * dy[o.y], wx[o.x] * wy[o.y]);
  }
  return vec3(rise.xy / float(step), rise.z);
}

// The ground's normal (planet frame) at `g` over the grid, at the camera-relative place `p`, and its `altitude` there
// (planet radii over the sphere).
vec3 terrainNormal(vec2 g, vec3 p, out float altitude) {
  int face = int(drawUser[4].w);
  float step = drawUser[3].w;
  vec3 look = kTerrainFaceLook[face], up = kTerrainFaceUp[face], right = cross(up, look);
  vec2 xy = drawUser[5].zw + g * step;
  vec3 q = look + xy.x * right - xy.y * up;
  float l = length(q);
  vec3 dir = q / l;
  float morph = saturate((length(p) - drawUser[2].z) / max(drawUser[2].w - drawUser[2].z, 1e-9));
  vec3 rise = morph < 1.0 ? terrainRise(g, 1) : vec3(0.0);
  if (morph > 0.0) rise = mix(rise, terrainRise(g, 2), morph);
  altitude = rise.z;
  // The ground's run over a vertex along the grid's x (the face's right) and y (down its up).
  vec3 alongX = (right - dir * dot(dir, right)) * (step / l) + dir * rise.x;
  vec3 alongY = (dir * dot(dir, up) - up) * (step / l) + dir * rise.y;
  return normalize(cross(alongY, alongX));
}

#endif
