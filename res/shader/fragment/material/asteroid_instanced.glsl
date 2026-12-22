#include fragment
#include deferred
#include gamma
#include fdm
#include color
#include math
#include fog
#include dither
#include asteroid_tint


#group 1
uniform sampler2D texDiffuse;

in vec3 objPos;
in float vertScale;
flat in float vertFade;
flat in float vertSeed;
flat in vec3 vertTint;

void main() {
  if (vertFade != 0.0) {
    float n = ditherAt(gl_FragCoord.xy);
    if (vertFade > 0.0 ? n >= vertFade : n < -vertFade) discard;
  }
  vec3 N = normalize(normal);
  float fdmLo, fdmHi, fdmT;
  getFDMParams(fdmLo, fdmHi, fdmT);
  vec3 fdmPos = vertScale * objPos;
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
  c = asteroidTint(vertSeed, objPos, c);
  c *= mix(vertTint * 0.72, vertTint, ao);
  float rough = clamp(1.08 - max(vertTint.b, vertTint.r * 0.6) * 0.22, 0.68, 1.0);

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(c);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(rough);
  setMaterial(Material_Diffuse);
}
