/* -- The travel drive's sheath round a hull ---------------------------------------
   A hull mesh drawn again a little outside its own surface (each vertex pushed
   out along its normal by `inflate`), so the sheath hugs the ship's shape. While
   the drive snaps in (`stretch` > 0) the faces looking back are dragged out
   behind the ship by up to `stretch`; while it snaps out (`stretch` < 0) the
   faces looking ahead are thrown on past it.

   Requires the group-2 DrawBlock (draw_block.glsl): mWorld, mWorldIT, and
     drawUser[1]: xyz the ship's forward (world), w inflate (world units)
     drawUser[2]: w stretch (world units, signed)
----------------------------------------------------------------------------- */

#include vertex_scene

void main() {
  VS_BEGIN
  normal = normalize((mWorldIT * vec4(vertex_normal, 0)).xyz);
  vec3 fwd = drawUser[1].xyz;
  float inflate = drawUser[1].w;
  float stretch = drawUser[2].w;
  vec4 wp = mWorld * vec4(vertex_position, 1.0);
  wp.xyz += normal * inflate;
  float facing = dot(normal, fwd);
  wp.xyz -= fwd * (stretch > 0.0 ? stretch * max(0.0, -facing) : stretch * max(0.0, facing));
  pos = wp.xyz;
  vertPos = vertex_position;
  gl_Position = mProj * (mView * wp);
  VS_END
}
