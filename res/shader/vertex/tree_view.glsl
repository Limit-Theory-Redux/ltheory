/* -- A tree as one of its pictures' views (`TreeImages`) --------------------------------------------------
   Its quads (include/tree_quads) seen from afar along `from`, the ball round it over the viewport's share a view
   gives it. `vertex_position` xy the quad's corner, z which quad; `vertex_normal` x how many.
----------------------------------------------------------------------------- */

#include common
#include view_block
#include vertex_base
#include tree_images
#include tree_quads

#group 2
layout(std140) uniform Params {
  vec4 view;  // x: the kind; y, z: the view
};

// From the ball's middle, over its radius.
out vec3 treeAt;
// xy the quad's corner; z its picture (-1 a branch); w the sky it sees.
out vec4 treeCard;
out vec3 treeAcross;
out vec3 treeFace;
// From the crown's middle.
out vec3 treeOut;

void main() {
  VS_BEGIN
  pos = normal = vec3(0.0);
  flogz = 1.0;
  int kind = int(view.x + 0.5);
  vec3 from = treeViewFrom(view.yz), across, over;
  treeViewAxes(from, across, over);
  vec4 ball = treeBall(kind);
  TreeQuad q;
  gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
  int quad = int(vertex_position.z + 0.5), count = int(vertex_normal.x + 0.5);
  if (treeQuad(kind, quad, count, vertex_position.xy, vec4(from, 0.0), q)) {
    vec3 p = (q.at - vec3(0.0, 0.5, 0.0)) / ball.x;
    gl_Position = vec4(vec2(dot(p, across), dot(p, over)) * kTreeFill, 0.5 - 0.49 * dot(p, from), 1.0);
    treeAt = p;
  } else {
    treeAt = vec3(0.0);
  }
  treeCard = vec4(vertex_position.xy, q.leaf, q.sky);
  treeAcross = q.across;
  treeFace = q.face;
  treeOut = q.at - vec3(0.0, ball.w, 0.0);
}
