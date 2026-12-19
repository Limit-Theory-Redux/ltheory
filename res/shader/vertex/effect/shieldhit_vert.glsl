/* -- Shield Hit Vertex Shader -------------------------------------------------
   Warps the shield shell organically around the impact direction so hits never
   read as a rigid perfect sphere: an inward impact dent + expanding ripple wave
   combined with subtle asymmetric harmonic surface undulation.
----------------------------------------------------------------------------- */

#include vertex_scene

out vec3 objPos;

#define hitDir (drawUser[1].xyz)
#define age    (drawUser[1].w)

void main() {
  VS_BEGIN
  vec3 p = normalize(vertex_position);
  vec3 h = normalize(hitDir);
  float cosA = clamp(dot(p, h), -1.0, 1.0);
  float angle = acos(cosA);

  // Localized impact ripple + subtle asymmetric field warp
  float localMask = 1.0 - smoothstep(0.15, 0.95, angle);
  float waveFront = age * 0.85;
  float ripple = sin((angle - waveFront) * 18.0)
               * exp(-pow((angle - waveFront) / 0.22, 2.0))
               * (1.0 - age) * 0.065;
  float dent = -exp(-pow(angle / 0.22, 2.0)) * (1.0 - age) * 0.055;
  float organic = (sin(p.x * 5.3 + p.y * 4.1 + age * 6.0)
                 + cos(p.z * 4.7 - p.x * 3.9 + age * 5.0)) * 0.025 * localMask;

  vec3 warped = vertex_position * (1.0 + ripple + dent + organic);

  normal = normalize((mWorldIT * vec4(vertex_normal, 0.0)).xyz);
  objPos = warped;
  vec4 wp = mWorld * vec4(warped, 1.0);
  pos = wp.xyz;
  gl_Position = mProj * (mView * wp);
  VS_END
}
