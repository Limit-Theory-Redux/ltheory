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
  vec3 V = normalize(pos - eye);
  float fdmLo, fdmHi, fdmT;
  getFDMParams(fdmLo, fdmHi, fdmT);
  vec3 fdmPos = vertScale * vertPos.xyz;
  vec4 fdmColor = mix(
    texture(texDiffuse, triplanarCoords(fdmLo * fdmPos)),
    texture(texDiffuse, triplanarCoords(fdmHi * fdmPos)),
    fdmT);
  vec3 c = linear(fdmColor.xyz);
  c *= radians(360.0);
  c *= uv.x;
  c *= c;
  c = asteroidTint(vertSeed, vertPos.xyz, c);
  float ao = clamp(uv.x, 0.0, 1.0);
  c *= mix(vertTint * 0.68, vertTint, ao);
  float rough = clamp(1.08 - max(vertTint.b, vertTint.r * 0.6) * 0.22, 0.68, 1.0);

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(c);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(rough);
  setMaterial(Material_Diffuse);
}
