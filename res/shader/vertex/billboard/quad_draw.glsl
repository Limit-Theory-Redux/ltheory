// Draw-block variant of quad.glsl for scene passes: mWorld and the sprite size
// come from the group-2 DrawBlock (drawUser[1].x = size). The fog in front of its
// centre goes along (`vFog`: rgb the light it adds, a how much shows through), for
// sprites far smaller than a cell of the fog's grid.
#include vertex_scene
#include math

// The scene fragment stages' environment maps come first in group 0.
#group 0
uniform samplerCube envMap;
uniform samplerCube irMap;
#include fog

flat out vec4 vFog;

#define size (drawUser[1].x)

void main() {
  VS_BEGIN
  vec4 wp = mWorld * vec4(vertPos, 1.0);
  vec3 look = normalize(eye - wp.xyz);
  vec3 up = normalize(ortho(look));
  vec3 right = cross(look, up);
  vFog = fogTo(mWorld[3].xyz);
  wp.xyz += size * uv.x * right;
  wp.xyz += size * uv.y * up;
  pos = wp.xyz;
  gl_Position = mProj * (mView * wp);
  VS_END
}
