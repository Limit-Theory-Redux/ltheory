#ifndef include_fog_grid
#define include_fog_grid

/* -- The space fog's froxel grid: its geometry ------------------------------------
   The fog (global haze, local nebula clouds, ion storms) lives in a grid aligned
   with the camera's frustum: froxels across the screen (x, y: the screen's uv,
   0..1, as the fullscreen passes' uv) times slices along the view rays (by
   distance from the eye, exponential: thin near the eye, thick far away).

   light/fog_fill fills one value per froxel (the media at its centre), light/
   fog_integrate accumulates them front to back, and include/fog reads the result
   at a fragment's own distance. All three store a slice per tile of a 2D atlas:
   fogGridTilesX tiles across, fogGridSlices / fogGridTilesX down, each tile the
   grid's x * y froxels (RenderCoreSystem makes the atlases; its fog.grid config
   sets x and y).

   The integrated value at a slice's far boundary k (1..fogGridSlices) is in tile
   k - 1; at the eye (boundary 0) it is no fog.
----------------------------------------------------------------------------- */

const int fogGridSlices = 64;
const int fogGridTilesX = 8;
const int fogGridTilesY = 8;     // fogGridSlices / fogGridTilesX
const float fogGridNear = 4.0;   // world units: the first slice is a sixth of this thick (ships are a hundredth of a unit)
const float fogGridFar = 2.0e5;  // world units: where the last slice ends (the local clouds' reach)

// The slice coordinate (0..fogGridSlices) of a distance from the eye.
float fogGridSliceOf(float dist) {
  return float(fogGridSlices) * log(1.0 + max(dist, 0.0) / fogGridNear) / log(1.0 + fogGridFar / fogGridNear);
}

// The distance from the eye of slice coordinate w.
float fogGridDistOf(float w) {
  return fogGridNear * (pow(1.0 + fogGridFar / fogGridNear, w / float(fogGridSlices)) - 1.0);
}

// The atlas uv of screen uv `xy` in tile k (froxels per tile `cells`), kept half a
// froxel inside the tile so the bilinear filter never reads the next one.
vec2 fogGridAtlasUV(vec2 xy, int k, vec2 cells) {
  vec2 inTile = clamp(xy * cells, vec2(0.5), cells - 0.5);
  vec2 tile = vec2(float(k % fogGridTilesX), float(k / fogGridTilesX));
  return (tile * cells + inTile) / (cells * vec2(float(fogGridTilesX), float(fogGridTilesY)));
}

#endif
