/* -- A planet's terrain ---------------------------------------------------------------
   The ground of every patch of a planet, over the whole view: the patches were drawn before with no more than their
   row and their distance (material/planet_terrain_seen, `PlanetTerrain.see`), and this shades each pixel once. Shaded as
   the patches are drawn, a ground of triangles about a pixel large runs its surface several times a pixel: a GPU
   shades two by two pixels for every triangle that touches one of them.

   It draws one pixel of every two by two of the screen's (`drawUser[0].xy`), into targets half as wide and high; the
   others keep what they showed a frame, two or three before (material/planet_terrain_kept).

   A pixel's place is its ray's at the distance seen; its patch's values (vertex/terrain's `drawUser`) lie in the shadow
   frame's texture, a row a patch from its second on, and its place over the patch's grid (include/terrain_slope) follows from both (`gridAt`).

   Its surface (include/planet_surface) is the far body's, in the star's shadow map as well: the hills' and
   mountains' shadows on the ground, and the ships' and stations' (include/planet_sun_shadow). The ground's
   close detail reads its noise from the baked volume (`PLANET_GROUND_VOLUME`, include/planet_ground). Its rivers are
   found by the pixel (`PLANET_RIVERS`, include/planet_channels), and so is the ground's slope
   (`PLANET_TILE_SLOPE`, include/terrain_slope). Its ground bears the marks of what happens on it
   (`PLANET_GROUND_MARKS`, include/ground_marks), and it lies in the shade of its trees (`PLANET_TREES`,
   include/terrain_tree_shade).
----------------------------------------------------------------------------- */

#include fragment

// The screen's size, in place of this pass's: what a pixel spans is one of the screen's.
vec4 screenViewport;
#define ubo_viewport screenViewport
#define pixelWidth(x) (0.5 * fwidth(x))

#define PLANET_GROUND_VOLUME
#include planet_sun_shadow
#group 3
uniform sampler3D groundVolume; // gen/ground_noise (include/planet_ground)
uniform sampler3D groundCells;  // gen/ground_cells (include/ground_marks)
uniform sampler2D drainage;     // its drainage cells (`PlanetChannelMap`, include/planet_channels)
#include draw_block
#group 2
uniform sampler2D terrainSeen;  // material/planet_terrain_seen's

vec4 drawBlockUser(int i) { return drawUser[i]; }

// The pixel's patch and place, in place of what a mesh's vertices would hand it.
vec4 patchUser[7];
vec3 seenPos, seenLocal, seenGrid;
#define drawUser patchUser
#define pos seenPos
#define vertPos seenLocal
#define vertNormal seenGrid

#define PLANET_RIVERS
#define PLANET_ROCK_SHADE
#define PLANET_GROUND_MARKS
#include terrain_rock_shade
#define PLANET_TREES
#include terrain_tree_shade
#define PLANET_TILE_SLOPE
#include terrain_slope
#define PLANET_SEEN
#define main shadeGround
#include planet_surface
#undef main

// The place over the patch's grid (vertices) of the point `local` from its centre on the sphere (planet radii). From the
// centre's own place over the face by small quantities alone (include/terrain_grid).
vec2 gridAt(vec3 local) {
  int face = int(drawUser[4].w);
  vec3 look = kTerrainFaceLook[face], up = kTerrainFaceUp[face], right = cross(up, look);
  float n = drawUser[1].z, step = drawUser[3].w;
  vec2 mid = drawUser[5].zw + 0.5 * n * step;
  float ahead = dot(terrainCentre + local, look);
  vec2 off = vec2(dot(local, right), -dot(local, up)) - mid * dot(local, look);
  return 0.5 * n + off / (ahead * step);
}

void main() {
  ivec2 size = textureSize(terrainSeen, 0), px = 2 * ivec2(gl_FragCoord.xy) + ivec2(drawBlockUser(0).xy);
  if (any(greaterThanEqual(px, size))) discard;
  screenViewport = vec4(0.0, 0.0, vec2(size));
  vec2 seen = texelFetch(terrainSeen, px, 0).xy;
  if (seen.x < 0.5) discard;
  int row = int(seen.x + 0.5);
  for (int k = 0; k < 7; ++k) patchUser[k] = texelFetch(terrainShadowFrame, ivec2(k, row), 0);
  // (Another planet's ground is that one's to shade.)
  if (float(row) < drawScale.z || float(row) >= drawScale.w) discard;
  // The ray of its own pixel, not of the middle of the four.
  vec4 ahead = mProjInv * vec4(2.0 * (vec2(px) + 0.5) / vec2(size) - 1.0, -1.0, 1.0);
  vec3 ray = normalize(mat3(mViewInv) * (ahead.xyz / ahead.w)) * seen.y;
  seenPos = eye + ray;
  seenLocal = transpose(mat3(mWorldIT)) * (ray - drawUser[3].xyz);
  seenGrid = vec3(0.0, clamp(gridAt(seenLocal), vec2(0.0), vec2(drawUser[1].z)));
  shadeGround();
}
