/* -- Asteroid World-View-Projection -------------------------------------------
   Extends standard WVP with per-asteroid non-uniform shape proportions packed
   into drawUser[1].xyz (defaulting to vec3(1.0) when unset) so every spawned
   rock and flying fragment can take on boulder, cigar, slab, spire, or wedge
   silhouettes with exact inverse-transpose normals.
----------------------------------------------------------------------------- */

#include vertex_scene

out vec3 objPos;

void main() {
  VS_BEGIN
  vec3 shape = drawUser[1].xyz;
  if (dot(shape, shape) < 0.0001) {
    shape = vec3(1.0);
  }
  vec3 shapedPos = vertex_position * shape;
  vec3 shapedNorm = normalize(vertex_normal / shape);
  normal = normalize((mWorldIT * vec4(shapedNorm, 0.0)).xyz);
  vec4 v = vec4(shapedPos, 1.0);
  objPos = shapedPos;
  vec4 wp = mWorld * v;
  pos = wp.xyz;
  gl_Position = mProj * (mView * wp);
  VS_END
}
