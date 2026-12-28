/* -- The shading of a planet's terrain over the whole view -------------------------------------------------
   The body of material/planet_terrain and of material/planet_terrain_afar, which defines `PLANET_FROM_AFAR` first: seen
   from high up, where a pixel is hundreds of metres wide and more, without what only shows nearer
   (include/planet_surface). What it leaves out has faded by the height one takes over from the other
   (`PlanetTerrain:isAfar`), so no change shows. After fragment.
----------------------------------------------------------------------------- */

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
  ivec2 size = textureSize(terrainSeen, 0), at = ivec2(gl_FragCoord.xy);
  // (From afar every other square of two by two of them, by turns, as on a chessboard; drawn side by side in the
  // target's left half, for a GPU shades pixels in groups, and those left out within one would save nothing.)
  if (drawBlockUser(0).z > 0.5) {
    ivec2 square = at / 2;
    square.x = 2 * square.x + ((square.y + int(drawBlockUser(0).z + 0.5) - 1) & 1);
    at = 2 * square + (at & 1);
  }
  ivec2 px = 2 * at + ivec2(drawBlockUser(0).xy);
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
