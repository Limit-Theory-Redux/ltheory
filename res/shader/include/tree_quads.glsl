#ifndef include_tree_quads
#define include_tree_quads

/* -- A tree's quads, from the texture that holds each kind's branches and sprays (`TreeImages`, `TreeGrowth`) --------
   Two rows a kind, its branches' pieces and its sprays, three texels each:
   - a piece: its one end and radius there; its other end and radius; 0.
   - a spray: its base and length; its axis (unit) and picture; its face (unit) and the share of the sky it sees.
   After them in the first row: the ball's radius, how many pieces and sprays, the crown's middle; its half breadth.
   Vertex stage; lengths and space as include/tree_images. Declares `treeShapes` where it is included (group 3).
---------------------------------------------------------------------------------- */

#group 3
uniform sampler2D treeShapes;

const int kTreeMost = 1024;  // TreeGrowth.MOST

struct TreeQuad {
  vec3 at;      // the corner
  vec3 across;  // the quad's axes: a branch's across the view
  vec3 face;    // its face: a branch's toward the eye
  float leaf;   // a spray's picture (4 on: a bough of them), -1 a branch
  float sky;    // the share of the sky it sees
  float chance; // its own chance (0..1)
  float thick;  // a branch's radius there
};

vec4 treeBall(int kind) {
  return texelFetch(treeShapes, ivec2(3 * kTreeMost, 2 * kind), 0);
}

float treeHalfBreadth(int kind) {
  return texelFetch(treeShapes, ivec2(3 * kTreeMost + 1, 2 * kind), 0).x;
}

// Quad `k` of the tree of `kind` drawn with `count` of them, its corner `corner` (-1..1), seen from
// `viewer`: its place (w 1), or the way to it from afar (w 0).
// Fewer than the tree has: its thickest branches, and as many of its sprays, larger by as much. False: none.
bool treeQuad(int kind, int k, int count, vec2 corner, vec4 viewer, out TreeQuad q) {
  vec4 ball = treeBall(kind);
  int branches = min(int(ball.y + 0.5), int(0.3 * float(count)));
  int sprays = min(int(ball.z + 0.5), count - branches);
  bool branch = k < branches;
  int n = branch ? k : k - branches;
  q = TreeQuad(vec3(0.0), vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), -1.0, 1.0, 0.0, 0.0);
  if (!branch && n >= sprays) return false;
  ivec2 at = ivec2(3 * n, 2 * kind + (branch ? 0 : 1));
  vec4 a = texelFetch(treeShapes, at, 0), b = texelFetch(treeShapes, at + ivec2(1, 0), 0);
  q.chance = fract(float(n) * 0.6180340);
  if (branch) {
    vec3 along = normalize(b.xyz - a.xyz + vec3(0.0, 1e-5, 0.0));
    // Each end faces the eye from where it is, as the next piece's does there.
    vec4 end = corner.y < 0.0 ? a : b;
    vec3 toEye = normalize(viewer.xyz - viewer.w * end.xyz);
    q.across = normalize(cross(along, toEye) + 1e-4 * vec3(1.0, 0.0, 0.3));
    q.face = cross(q.across, along);
    q.face *= dot(q.face, toEye) < 0.0 ? -1.0 : 1.0;
    q.at = end.xyz + along * (0.4 * end.w * corner.y) + q.across * (corner.x * end.w);
    q.thick = end.w;
    q.sky = 0.55;
    return true;
  }
  vec4 f = texelFetch(treeShapes, at + ivec2(2, 0), 0);
  float wider = sqrt(max(ball.z / float(max(sprays, 1)), 1.0));
  // One seen along its edge would show as a splinter.
  float size = a.w * wider * smoothstep(0.05, 0.32, abs(dot(f.xyz, normalize(viewer.xyz - viewer.w * a.xyz))));
  // A larger one shows a bough: as many more leaves, not larger ones.
  q.leaf = b.w + (wider > 1.2 ? 4.0 : 0.0);
  q.face = f.xyz;
  q.sky = f.w;
  q.across = cross(b.xyz, f.xyz);
  q.at = a.xyz + b.xyz * ((0.5 * corner.y + 0.5) * size) + q.across * (corner.x * 0.5 * size);
  return true;
}

#endif
