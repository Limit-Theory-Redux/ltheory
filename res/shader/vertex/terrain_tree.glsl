/* -- Trees and shrubs on a planet's terrain patch (`TerrainTrees`) --------------------------------------
   The shared mesh holds, for each of the atlas's cells (gen/terrain_trees) on one drawn patch of the terrain, a tree's
   quads: near by its branches and sprays of leaves (include/tree_quads), fewer and larger ones farther off; past that
   one, its picture (include/tree_images).
   - Vertex: `vertex_position` xy the quad's corner (-1, 1), z which quad; `vertex_normal` x how many (1 its picture);
     `vertex_uv` its cell.
   - It stands on the ground as that patch draws it (include/terrain_place), turned at chance, and shrinks away as it
     comes to span a couple of pixels and, over a short way, at a distance of its own in the last part of its range:
     the ground shows as many crowns as trees are gone (include/terrain_tree_shade `treesDrawn`).
   - The tree's space is include/tree_images'; `treeEast` its x axis in the world (its y is up).
   - `treeAt` xyz the corner from the ball's middle (tree's heights); w the sky a spray sees.
   - `treeCard` xy the place over the quad (-1..1); z a spray's picture, -1 a branch, -2 the whole tree; w a branch's
     radius (heights).
   - `treeAcross`, `treeFace` the quad's axes (tree's space).
   - `treeSelf` x its height (metres); y the atlas's texel (include/terrain_tree_shape); z its own chance; w the ball's
     radius (heights).
   - `treeView` the place over the views it is seen from.
   The group-2 DrawBlock is the patch's, as vertex/terrain_rock's.
----------------------------------------------------------------------------- */

#include vertex_scene
#include terrain_place
#include terrain_tree_shape
#include tree_images

#group 3
uniform sampler2D rockAtlas;

#include tree_quads

out vec4 treeAt;
out vec4 treeCard;
out vec3 treeAcross;
out vec3 treeFace;
flat out vec3 treeEast;
flat out vec4 treeSelf;
flat out vec2 treeView;

const int kRockTile = 80;  // the atlas's tile (texels)

vec3 treeHash(vec3 p) {
  p = fract(p * vec3(0.1031, 0.1030, 0.0973));
  p += dot(p, p.yxz + 33.33);
  return fract((p.xxy + p.yxx) * p.zyx);
}

void main() {
  VS_BEGIN
  gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
  treeAt = vec4(0.0);
  treeCard = vec4(0.0);
  treeAcross = vec3(1.0, 0.0, 0.0);
  treeFace = vec3(0.0, 0.0, 1.0);
  treeEast = vec3(1.0, 0.0, 0.0);
  treeSelf = vec4(1.0, 0.0, 0.0, 1.0);
  treeView = vec2(0.0);
  float ahead = 0.0;  // how much nearer than its quad a picture stands in the depth buffer
  vec2 cell = floor(vertex_uv + 0.5);
  ivec2 texel = ivec2(drawUser[0].xy + 0.5) + ivec2(cell);
  vec4 t = texelFetch(rockAtlas, texel, 0);
  float height = t.z;
  if (height > 0.0) {
    vec2 g = (cell + t.xy) * (drawUser[1].z / drawUser[0].z);
    vec3 foot = drawnGround(g);
    vec3 up = normalize(mat3(mWorldIT) * normalize(drawUser[4].xyz + foot));
    vec3 footEye = drawUser[3].xyz + mat3(mWorld) * foot;
    float unit = drawScale.x / drawUser[5].y;  // a metre in the world
    float distM = length(footEye) / unit;
    float pixelM = max(distM * drawUser[1].w, 1e-6);
    vec3 own = treeHash(vec3(texel % ivec2(kRockTile), drawUser[0].w));
    float ends = mix(drawUser[2].x, drawUser[2].y, fract(own.x + 5.3 * own.y + 2.9 * own.z));
    float shown = smoothstep(1.5, 4.0, height / pixelM) * (1.0 - smoothstep(0.97 * ends, ends, distM));
    TreeKind tree = treeUnpack(t.w);
    // A shrub right at the eye would hide all else.
    if (treeShrub(tree.kind)) shown *= smoothstep(1.5, 3.5, distM);
    vec3 e = normalize(cross(up, abs(up.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
    float turn = 6.2831853 * own.z;
    vec3 east = cos(turn) * e + sin(turn) * cross(up, e);
    mat3 toWorld = mat3(east, up, cross(east, up));
    vec4 ball = treeBall(tree.kind);
    vec3 middle = vec3(0.0, 0.5, 0.0);
    vec3 toEye = normalize(-(footEye / unit) * toWorld - middle * height);
    int count = int(vertex_normal.x + 0.5);
    vec2 corner = vertex_position.xy;
    bool drawn = shown > 0.0;
    vec3 at;
    if (count == 1) {
      // As broad as it is, and as tall as the eye sees it from its height over it.
      vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), toEye) + vec3(1e-5, 0.0, 0.0));
      float down = abs(toEye.y), wide = treeHalfBreadth(tree.kind);
      float tall = min(0.52 * sqrt(max(1.0 - down * down, 0.0)) + wide * down + 0.02, ball.x);
      at = side * (corner.x * wide) + cross(toEye, side) * (corner.y * tall);
      treeCard = vec4(corner, -2.0, 0.0);
      treeAt = vec4(at, 1.0);
      treeView = treeViewAt(toEye);
    } else {
      TreeQuad q;
      vec4 eyeT = vec4(-(footEye / unit) * toWorld / height, 1.0);
      drawn = treeQuad(tree.kind, int(vertex_position.z + 0.5), count, corner, eyeT, q) && drawn;
      if (q.leaf < -0.5) {
        // A twig thinner than a pixel is left to its leaves.
        drawn = drawn && height * 0.02 > 0.15 * pixelM;
      } else if (tree.shed > 0.8 && !treeNeedles(tree.kind) && q.chance > 0.12) {
        drawn = false;  // shed
      }
      at = q.at - middle;
      treeCard = vec4(corner, q.leaf, q.thick);
      treeAt = vec4(at, q.sky);
      treeAcross = q.across;
      treeFace = q.face;
    }
    if (drawn) {
      // Each its own: broader or slimmer, leaning, its trunk a little bent.
      vec3 stands = at + middle;
      vec2 lean = 0.17 * (own.xy - 0.5), bend = 0.14 * (own.yx - 0.5);
      if (tree.kind == kTreeSpruce) lean = bend = vec2(0.0);
      stands.xz = stands.xz * mix(0.82, 1.2, fract(own.x + 3.7 * own.y)) + lean * stands.y + bend * stands.y * stands.y;
      vec3 worldM = toWorld * (stands * (height * shown));
      pos = footEye + worldM * unit;
      treeEast = east;
      treeSelf = vec4(height, t.w, own.x, ball.x);
      normal = -normalize(pos);
      vertNormal = up;
      vertPos = own * 40.0;
      uv = vec2(distM, 0.0);
      gl_Position = mProj * (mView * vec4(pos, 1.0));
      // The quad faces the eye and passes under the ground seen from above: as near as the tree's near side.
      if (count == 1) ahead = min(0.5 * height * unit, 0.3 * gl_Position.w);
    }
  }
  VS_END
  sceneClipZ *= gl_Position.w / (gl_Position.w - ahead);
}
