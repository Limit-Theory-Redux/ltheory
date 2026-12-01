#include fragment
#include deferred
#include gamma
#include fdm
#include color
#include math
#include draw_block
#include asteroid_surface

#define scale (drawScale.x)

// A procedural asteroid drawn as its own mesh (asteroids near the player, the
// showcase); `material/asteroid_proc_instanced` is the belt's. Both shade
// through `asteroidSurface` (include/asteroid_surface.glsl).
#group 1
layout(std140) uniform MaterialParams {
  vec4 surfA;
  vec4 surfB;
  vec4 surfC;
};
uniform sampler2D texDiffuse;

void main() {
  vec3 N = normalize(normal);
  float fdmLo, fdmHi, fdmT;
  getFDMParams(fdmLo, fdmHi, fdmT);
  vec3 fdmPos = scale * vertPos.xyz;
  // Blended triplanar at both detail frequencies (see asTriWeights)
  vec3 tw = asTriWeights(vertNormal);
  vec3 pLo = fdmLo * fdmPos;
  vec3 pHi = fdmHi * fdmPos;
  vec4 texLo = texture(texDiffuse, pLo.yz) * tw.x + texture(texDiffuse, pLo.zx) * tw.y + texture(texDiffuse, pLo.xy) * tw.z;
  vec4 texHi = texture(texDiffuse, pHi.yz) * tw.x + texture(texDiffuse, pHi.zx) * tw.y + texture(texDiffuse, pHi.xy) * tw.z;
  vec4 fdmColor = mix(texLo, texHi, fdmT);
  // The texture's luminance around 1 (the rock texture averages ~0.4 linear)
  // The texture's detail around 1: its luminance over its own average (the last mip)
  float texAvg = lum(linear(textureLod(texDiffuse, vec2(0.5), 16.0).xyz));
  float detail = clamp(lum(linear(fdmColor.xyz)) / max(texAvg, 1e-3), 0.0, 2.5);
  float ao = uv.x;

  // Relief finer than the mesh: grit, crests and pits on every face
  N = asBump(N, pos, scale * asRelief(vertPos.xyz + surfA.y));

  vec3 albedo;
  float rough, mat;
  asteroidSurface(vertPos.xyz, detail, ao, surfA, surfB, surfC, albedo, rough, mat);
  albedo *= ao;

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(albedo);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(rough);
  setMaterial(mat);
}
