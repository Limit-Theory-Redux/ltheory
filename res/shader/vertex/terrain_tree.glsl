/* -- Trees and shrubs on a planet's terrain patch (`TerrainTrees`) --------------------------------------
   The shared mesh holds, for each of the atlas's cells (gen/terrain_trees) on one drawn patch of the terrain, a tree's
   quads: its trunk, then its crown's, all turned to the eye. Near by a crown is many clumps of leaves over its
   surface, farther off fewer and larger ones, and far off one quad that is the crown whole.
   - Vertex: `vertex_position` xy the quad's corner (-1, 1), z which quad (0 the trunk); `vertex_normal` x how many the
     crown has; `vertex_uv` its cell.
   - It stands on the ground as that patch draws it (include/terrain_place), and shrinks away as it comes to span a
     couple of pixels and toward the end of its range.
   - `treeAt` its corner over the crown (material/planet_tree): the offset from the crown's middle (world's axes,
     metres); w how high it lies (a share of the tree's height).
   - `treeCard` xy the place over the quad (-1..1); z its quad's half breadth (metres); w 0 the trunk, 1 a clump of
     leaves, 2 a whole crown.
   - `treeSelf` x, y the crown's half breadth and half height (metres); z the atlas's texel
     (include/terrain_tree_shape); w its own chance (0..1).
   The group-2 DrawBlock is the patch's, as vertex/terrain_rock's.
----------------------------------------------------------------------------- */

#include vertex_scene
#include terrain_place
#include terrain_tree_shape

#group 3
uniform sampler2D rockAtlas;

out vec4 treeAt;
out vec4 treeCard;
flat out vec4 treeSelf;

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
  treeSelf = vec4(1.0, 1.0, 0.0, 0.0);
  vec2 cell = floor(vertex_uv + 0.5);
  ivec2 texel = ivec2(drawUser[0].xy + 0.5) + ivec2(cell);
  vec4 t = texelFetch(rockAtlas, texel, 0);
  float height = t.z;
  vec2 g = (cell + t.xy) * (drawUser[1].z / drawUser[0].z);
  mat3 toWorld = mat3(mWorld);
  float metre = 1.0 / drawUser[5].y;
  if (height > 0.0) {
    vec3 foot = drawnGround(g);
    vec3 up = normalize(mat3(mWorldIT) * normalize(drawUser[4].xyz + foot));
    vec3 footEye = drawUser[3].xyz + toWorld * foot;
    float unit = metre * drawScale.x;  // a metre in the world
    float distM = length(footEye) / unit;
    float shown = smoothstep(1.5, 4.0, height / max(distM * drawUser[1].w, 1e-6))
                * (1.0 - smoothstep(drawUser[2].x, drawUser[2].y, distM));
    TreeKind tree = treeUnpack(t.w);
    vec3 crown = treeCrown(tree.kind, height);
    vec3 seed = vec3(texel % ivec2(kRockTile), drawUser[0].w);
    vec3 own = treeHash(seed);
    crown.xy *= vec2(mix(0.88, 1.14, own.x), mix(0.9, 1.08, own.y));
    vec3 toEye = normalize(-footEye - up * (crown.z * unit));
    vec3 side = normalize(cross(up, toEye) + 1e-5 * up.yzx);
    vec3 over = cross(toEye, side);  // up as the eye sees it
    float count = vertex_normal.x;
    vec2 corner = vertex_position.xy;
    vec3 local;  // from the crown's middle
    if (vertex_position.z < 0.5) {
      // The trunk: from under the ground up into the crown, leaning a little.
      float top = 0.5 + 0.5 * corner.y;
      float thick = 1.7 * (0.012 * height + 0.05);  // as broad as its foot (material/planet_tree narrows it)
      float from = -0.06 * height, to = crown.z + (tree.kind == kTreeConifer ? 0.3 : 0.1) * crown.y;
      if (tree.kind == kTreeShrub) thick = 0.0;
      vec3 lean = 0.05 * height * ((own.y - 0.5) * side + (own.z - 0.5) * cross(up, side)) * top;
      local = up * (mix(from, to, top) - crown.z) + side * (corner.x * thick) + lean;
      treeCard = vec4(corner, thick, 0.0);
    } else if (count < 1.5) {
      // The crown whole: as broad as it is, and as tall as the eye sees it from its height over it.
      float down = abs(dot(up, toEye));
      float tall = mix(crown.y, crown.x, down * down);
      local = (side * (corner.x * crown.x) + over * (corner.y * tall)) * 1.12;
      treeCard = vec4(corner * 1.12, crown.x, 2.0);
    } else {
      // A clump: over the crown's surface, evenly but for its own chance.
      float k = vertex_position.z - 0.5;
      vec3 h = treeHash(seed + 11.3 * vertex_position.z);
      float a = 2.3999632 * k + 6.2831853 * own.z;
      vec3 e1 = normalize(cross(up, abs(up.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
      vec3 round0 = cos(a) * e1 + sin(a) * cross(up, e1);
      float size = crown.x * clamp(2.5 / sqrt(count), 0.3, 0.8) * mix(0.8, 1.2, h.y);
      if (tree.kind == kTreeConifer) {
        // Its boughs, longest at the foot.
        float z = 1.0 - sqrt(1.0 - 0.985 * k / count);
        float reach = crown.x * (1.0 - z);
        size = min(size, 0.75 * reach + 0.16 * crown.x);
        local = up * (crown.y * (2.0 * z - 0.97) + 0.1 * size)
              + round0 * (max(reach - 0.6 * size, 0.0) * (0.75 + 0.5 * h.x));
        local += side * (corner.x * size * 1.1) + over * (corner.y * size * 1.1);
      } else {
        float z = 1.0 - 1.75 * k / count;  // few beneath, where no light comes
        float ring = sqrt(max(1.0 - z * z, 0.0));
        vec2 inner = max(crown.xy - vec2(0.75, 0.6) * min(size, crown.y), vec2(0.0)) * (0.8 + 0.3 * h.x);
        local = up * (inner.y * z) + round0 * (inner.x * ring);
        float flat0 = tree.kind == kTreeUmbrella ? 0.5 : 0.9;
        local += side * (corner.x * size) + over * (corner.y * size * mix(flat0, 1.0, abs(dot(up, toEye))));
      }
      treeCard = vec4(corner, size, 1.0);
    }
    if (shown > 0.0 && !(tree.kind == kTreeShrub && vertex_position.z < 0.5)) {
      vec3 worldM = (up * crown.z + local) * shown;
      pos = footEye + worldM * unit;
      treeAt = vec4(local, saturate((crown.z + dot(local, up)) / height));
      treeSelf = vec4(crown.xy, t.w, own.x);
      normal = toEye;
      vertNormal = up * height;
      vertPos = vec3(own.yz * 40.0, 7.0 * vertex_position.z);
      uv = vec2(distM, 0.0);
      gl_Position = mProj * (mView * vec4(pos, 1.0));
    }
  }
  VS_END
}
