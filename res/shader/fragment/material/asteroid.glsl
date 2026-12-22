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

in vec3 objPos;

void main() {
  fadeOut();
  vec3 N = normalize(normal);
  float fdmLo, fdmHi, fdmT;
  getFDMParams(fdmLo, fdmHi, fdmT);
  vec3 fdmPos = scale * objPos;
  vec3 w = triplanarWeights();
  vec3 pLo = fdmLo * fdmPos;
  vec3 pHi = fdmHi * fdmPos;
  vec3 colLo = texture(texDiffuse, pLo.yz).xyz * w.x
             + texture(texDiffuse, pLo.xz).xyz * w.y
             + texture(texDiffuse, pLo.xy).xyz * w.z;
  vec3 colHi = texture(texDiffuse, pHi.yz).xyz * w.x
             + texture(texDiffuse, pHi.xz).xyz * w.y
             + texture(texDiffuse, pHi.xy).xyz * w.z;
  vec3 baseLin = linear(mix(colLo, colHi, fdmT));

  N = perturbNormalFromHeight(N, pos, lum(baseLin), 2.4);

  float ao = clamp(uv.x, 0.0, 1.0);
  vec3 c = baseLin * 2.2 * mix(0.25, 1.0, ao);
  c = asteroidTint(tintSeed, objPos, c);

  // Per-asteroid mineral tint (drawUser[0].xyz) and roughness (drawUser[0].w),
  // defaulting to neutral rock if unset (legacy/testbed callers).
  vec3 tint = drawUser[0].xyz;
  if (dot(tint, tint) < 0.0001) {
    tint = vec3(1.0);
  }
  float rough = drawUser[0].w > 0.01 ? drawUser[0].w : 1.0;
  c *= mix(tint * 0.72, tint, ao);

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
