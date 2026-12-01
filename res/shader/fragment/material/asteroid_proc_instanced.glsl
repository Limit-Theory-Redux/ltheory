#include fragment
#include deferred
#include gamma
#include fdm
#include color
#include math
#include asteroid_surface

// Procedural asteroids in belts and rings (vertex/wvp_instanced_asteroid): the
// variant's surface comes from the draw, each rock jitters its tint a little.
#group 1
uniform sampler2D texDiffuse;

in float vertScale;
in float vertJitter;
in vec4 vSurfA;
in vec4 vSurfB;
in vec4 vSurfC;

void main() {
  vec3 N = normalize(normal);
  float fdmLo, fdmHi, fdmT;
  getFDMParams(fdmLo, fdmHi, fdmT);
  vec3 fdmPos = vertScale * vertPos.xyz;
  // Blended triplanar at both detail frequencies (see asTriWeights)
  vec3 tw = asTriWeights(vertNormal);
  vec3 pLo = fdmLo * fdmPos;
  vec3 pHi = fdmHi * fdmPos;
  vec4 texLo = texture(texDiffuse, pLo.yz) * tw.x + texture(texDiffuse, pLo.zx) * tw.y + texture(texDiffuse, pLo.xy) * tw.z;
  vec4 texHi = texture(texDiffuse, pHi.yz) * tw.x + texture(texDiffuse, pHi.zx) * tw.y + texture(texDiffuse, pHi.xy) * tw.z;
  vec4 fdmColor = mix(texLo, texHi, fdmT);
  // The texture's detail around 1: its luminance over its own average (the last mip)
  float texAvg = lum(linear(textureLod(texDiffuse, vec2(0.5), 16.0).xyz));
  float detail = clamp(lum(linear(fdmColor.xyz)) / max(texAvg, 1e-3), 0.0, 2.5);
  float ao = uv.x;

  vec4 sB = vSurfB;
  sB.rgb *= 1.0 + 0.12 * vertJitter * vec3(1.0, 0.8, 0.6);
  // Each rock its own stretch of the variant's pattern
  vec4 sA = vSurfA;
  sA.y += 37.0 * vertJitter;

  // Relief finer than the mesh: grit, crests and pits on every face
  N = asBump(N, pos, vertScale * asRelief(vertPos.xyz + sA.y));

  vec3 albedo;
  float rough, mat;
  asteroidSurface(vertPos.xyz, detail, ao, sA, sB, vSurfC, albedo, rough, mat);
  albedo *= ao;

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(albedo);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(rough);
  setMaterial(mat);
}
