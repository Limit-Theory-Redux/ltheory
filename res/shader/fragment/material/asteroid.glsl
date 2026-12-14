#include fragment
#include deferred
#include gamma
#include fdm
#include color
#include math
#include fog
#include draw_block
#include fade
#include asteroid_tint

#define scale (drawScale.x)

#group 1
layout(std140) uniform MaterialParams {
  float tintSeed;  // 0..1, AsteroidMotion's phase over 2pi, as the far rock
};
uniform sampler2D texDiffuse;

void main() {
  fadeOut();
  vec3 N = normalize(normal);
  vec3 V = normalize(pos - eye);
  float fdmLo, fdmHi, fdmT;
  getFDMParams(fdmLo, fdmHi, fdmT);
  vec3 fdmPos = scale * vertPos.xyz;
  vec4 fdmColor = mix(
    texture(texDiffuse, triplanarCoords(fdmLo * fdmPos)),
    texture(texDiffuse, triplanarCoords(fdmHi * fdmPos)),
    fdmT);
  vec3 c = linear(fdmColor.xyz);
  c *= radians(360.0);
  c *= uv.x;
  c *= c;
  c = asteroidTint(tintSeed, vertPos.xyz, c);

  // Per-asteroid mineral tint (drawUser[0].xyz) and roughness (drawUser[0].w),
  // defaulting to neutral rock if unset (legacy/testbed callers).
  vec3 tint = drawUser[0].xyz;
  if (dot(tint, tint) < 0.0001) {
    tint = vec3(1.0);
  }
  float rough = drawUser[0].w > 0.01 ? drawUser[0].w : 1.0;
  float ao = clamp(uv.x, 0.0, 1.0);
  c *= mix(tint * 0.68, tint, ao);

  // Brief warm fissure glow along rock crevices during mining fracture bursts.
  float crackGlow = drawUser[1].w;
  if (crackGlow > 0.001) {
    float crevice = pow(1.0 - ao, 1.55);
    c += vec3(2.6, 1.05, 0.32) * crackGlow * crevice;
  }

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(c);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(rough);
  setMaterial(Material_Diffuse);
}
