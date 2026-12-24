/* -- Loose rocks on a planet's terrain patch (`TerrainRocks`) -----------------------------------------
   Each vertex placed by include/terrain_rock; material/planet_rock shades it, reading:
     uv          x: its height over the ground (a share of the rock's); y: the snow round it (0..15) and, in its
                 fraction, the rock's tint
     vertPos     its place in the rock's stone (metres, the planet's frame)
     vertNormal  the ground's up (world), as long as the rock is high (metres)
----------------------------------------------------------------------------- */

#include vertex_scene
#include terrain_rock

void main() {
  VS_BEGIN
  RockVertex v;
  if (rockVertex(v)) {
    pos = v.world;
    normal = normalize(mat3(mWorldIT) * v.normal);
    vertNormal = normalize(mat3(mWorldIT) * v.up) * v.tall;
    vertPos = v.grain;
    uv = vec2(v.above, floor(v.snow * 15.0 + 0.5) + 0.05 + 0.9 * v.tint);
    gl_Position = mProj * (mView * vec4(pos, 1.0));
  } else {
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
  }
  VS_END
}
