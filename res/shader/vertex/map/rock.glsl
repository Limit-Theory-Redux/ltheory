#include common
#include map_rock

/* A rock of a belt or ring on the map, large enough on screen to show its shape: the mesh the game
   draws for it, into the rocks' own layer (`MapRenderer:drawRocks`), which has depth. */

in vec3 vertex_position;
in vec3 vertex_normal;

out vec3 vPos;
out vec3 vNormal;
out vec3 vObject;

void main() {
  vec4 p = rockModel * vec4(vertex_position, 1.0);
  vPos = p.xyz;
  // Turned and scaled evenly: the matrix does for normals.
  vNormal = mat3(rockModel) * vertex_normal;
  vObject = vertex_position;
  vec4 c = rockProj * vec4((rockView * vec4(p.xyz, 1.0)).xyz, 1.0);
  // The map's projection spans ten decades; the layer's depth runs from the nearest distance to infinity.
  c.z = c.w - 2.0 * rockLight.w;
  gl_Position = c;
}
