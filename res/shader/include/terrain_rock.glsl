/* -- A loose rock on a planet's terrain (`TerrainRocks`) ------------------------------------------------
   Places a vertex of the shared rock mesh: a unit ball's for each of the cells of the rock atlas (gen/terrain_rocks)
   that lie on one drawn patch of the terrain (vertex/terrain_rock).
   - The rock stands on the ground as that patch draws it, morph and all (include/terrain_place): patches farther
     off are coarser, and on steep land metres off the ground they have up close.
   - Vertex: `vertex_position` its direction from the ball's centre; `vertex_uv` its cell.
   - The ball is stretched to a block's proportions and cut by planes at random, so each rock is an angular block
     of its own; part of it lies in the ground.
   - A rock shrinks away as it comes to span a couple of pixels, and toward the end of its size's range.
<<<<<<< HEAD
   Vertex stages only, after vertex_scene. The group-2 DrawBlock is the planet's, with:
     drawUser[0]  x, y: the tile's first texel in the rock atlas; z: a metre in planet radii; w: in world units
     drawUser[1]  x: the patch's vertex spacing (radians); y, z: where the rocks start to shrink and where none is
                  left (metres from the eye); w: their height over their breadth
     drawUser[2]  xyz: the patch's centre on the sphere relative to the eye (world units); w: a pixel's angle
     drawUser[3]  xyz: the centre's direction in the planet's frame; w: the patch's salt
     drawUser[4]  x: the clouds' time; y: the planet's radius (metres), for material/planet_rock
=======
   Vertex stages only, after vertex_scene. The group-2 DrawBlock is the patch's (vertex/terrain), but for:
     drawUser[0]  x, y: the patch's first cell in the rock atlas (texels); z: its cells a side; w: the rocks' salt
     drawUser[1]  w: a pixel's angle
     drawUser[2]  x, y: where the rocks start to shrink and where none is left (metres from the eye)
     drawUser[5]  x: their height over their breadth
>>>>>>> feat/planet-rocks
----------------------------------------------------------------------------- */

#include terrain_place

#group 3
uniform sampler2D rockAtlas;

const int kRockTile = 48;  // the atlas's tile (texels)
const int kRockCuts = 9;

vec3 rockHash(vec3 p) {
  p = fract(p * vec3(0.1031, 0.1030, 0.0973));
  p += dot(p, p.yxz + 33.33);
  return fract((p.xxy + p.yxx) * p.zyx);
}

struct RockVertex {
  vec3 world;   // relative to the eye
  vec3 normal;  // planet frame
  vec3 up;      // planet frame
  vec3 grain;   // its place in the rock's own stone (metres)
  float above;  // over the ground (a share of the rock's height)
  float snow;   // lying round it (0..1)
  float tint;   // the rock's own (0..1)
};

// False where the cell holds no rock (or it has shrunk away).
bool rockVertex(out RockVertex v) {
  vec2 cell = floor(vertex_uv + 0.5);
  ivec2 texel = ivec2(drawUser[0].xy + 0.5) + ivec2(cell);
  vec4 t = texelFetch(rockAtlas, texel, 0);
  float size = t.z;
  v = RockVertex(vec3(0.0), vec3(0.0), vec3(0.0), vec3(0.0), 0.0, 0.0, 0.0);
  if (size <= 0.0) return false;
  vec2 g = (cell + t.xy) * (drawUser[1].z / drawUser[0].z);
  // None in the sea.
  if (texelAt(ivec2(g + 0.5)).x <= terrainFloor) return false;
  mat3 toWorld = mat3(mWorld);
  float metre = 1.0 / drawUser[5].y;
  vec3 foot = drawnGround(g);
  vec3 up = normalize(drawUser[4].xyz + foot);
  vec3 footEye = drawUser[3].xyz + toWorld * foot;
  float distM = length(footEye) / (metre * drawScale.x);
  float shown = smoothstep(2.0, 5.0, size / max(distM * drawUser[1].w, 1e-6))
              * (1.0 - smoothstep(drawUser[2].x, drawUser[2].y, distM));
  if (shown <= 0.0) return false;

  // Its cell in the atlas's tile, whichever patch it is drawn with.
  vec3 seed = vec3(texel % ivec2(kRockTile), drawUser[0].w);
  vec3 h0 = rockHash(seed), h1 = rockHash(seed + 19.7), h2 = rockHash(seed + 41.3);
  // Its half axes: its length, its breadth (`size`), its height.
  vec3 axes = 0.5 * size * vec3(mix(1.1, 1.6, h0.x), 1.0, drawUser[5].x * mix(0.7, 1.3, h0.y));
  // The ball cut by planes: the vertex drawn in to the nearest one across its way.
  vec3 dir = normalize(vertex_position);
  float reach = 1.0;
  vec3 face = dir;
  for (int i = 0; i < kRockCuts; ++i) {
    vec3 c = rockHash(seed + 7.13 * float(i + 1));
    float z = 2.0 * c.x - 1.0, a = 6.2831853 * c.y;
    vec3 cut = vec3(sqrt(max(1.0 - z * z, 0.0)) * vec2(cos(a), sin(a)), z);
    float at = mix(0.5, 0.9, c.z) / max(dot(dir, cut), 1e-3);
    if (at < reach) { reach = at; face = cut; }
  }
  vec3 p = dir * reach * axes;
  vec3 n = normalize(mix(face, dir, 0.15) / axes);

  // Turned about the ground's up, leaning a little, part of it buried.
  vec3 e1 = normalize(cross(up, abs(up.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  vec3 e2 = cross(up, e1);
  vec3 ez = normalize(up + 0.5 * (h1.x - 0.5) * e1 + 0.5 * (h1.y - 0.5) * e2);
  float a = 6.2831853 * h1.z;
  vec3 ex = normalize(cross(cos(a) * e1 + sin(a) * e2, ez));
  vec3 ey = cross(ez, ex);
  vec3 local = ex * p.x + ey * p.y + ez * p.z + up * axes.z * mix(0.1, 0.55, h2.x);
  v.world = footEye + toWorld * (local * shown * metre);
  v.normal = ex * n.x + ey * n.y + ez * n.z;
  v.up = up;
  v.grain = local + 37.0 * h2;
  v.above = dot(local, up) / (1.5 * axes.z);
  v.snow = t.w;
  v.tint = h2.z;
  return true;
}
