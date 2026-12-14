#include fragment
#include deferred
#include gamma
#include fdm
#include color
#include math
#include asteroid_instance
#include dither

// Procedural asteroids in belts and rings (vertex/wvp_instanced_asteroid): the
// variant's surface comes from the draw, each rock jitters its tint a little.
#group 1
uniform sampler2D texDiffuse;
uniform sampler3D texVeins;   // the variant's (AsteroidProcMesh.bakeVeins)

#include asteroid_surface

in float vertScale;
in float vertJitter;
in vec2 vertOre;
in vec4 vSurfA;
in vec4 vSurfB;
in vec4 vSurfC;
in vec4 vVeinXform;
flat in float vertFade;

void main() {
  // A level-of-detail switch, cross-faded: this mesh's share of the pixels (vertex stage's `vertFade`).
  if (vertFade != 0.0) {
    float n = ditherAt(gl_FragCoord.xy);
    if (vertFade > 0.0 ? n >= vertFade : n < -vertFade) discard;
  }
  vec3 N = normalize(normal);
  float fdmLo, fdmHi, fdmT;
  getFDMParams(fdmLo, fdmHi, fdmT);
  // How close the rock is: 1 while its fine detail spans pixels, 0 once a pixel
  // covers more of it than the detail is wide (then the costly layers are skipped)
  float near = 1.0 - smoothstep(0.004, 0.015, length(fwidth(vertPos.xyz)));
  float detail = asDetail(vertScale * vertPos.xyz, vertNormal, near, fdmLo, fdmHi, fdmT);
  float ao = uv.x;

  vec4 sB = vSurfB;
  sB.rgb *= 1.0 + 0.12 * vertJitter * vec3(1.0, 0.8, 0.6);
  // Each rock its own stretch of the variant's pattern
  vec4 sA = vSurfA;
  sA.y += 37.0 * vertJitter;

  // Its ore and the variant's veins (AsteroidProcMesh.bakeVeins)
  int oreIdx = int(vertOre.x + 0.5) - 1;
  bool hasOre = oreIdx >= 0 && oreIdx < AS_ORE_LOOKS && vVeinXform.w > 0.0;
  vec3 sp = vertPos.xyz + vec3(sA.y, sA.y * 1.7, sA.y * 0.6);
  vec3 vein = vec3(1e3, 1.0, 0.0);
  vec4 oreA = vec4(0.0);
  vec4 oreB = vec4(0.0);
  vec4 oreC = vec4(0.0);
  vec4 oreD = vec4(0.0);
  if (hasOre) {
    vein.xy = textureLod(texVeins, 0.5 * (asVeinWarp(vertPos.xyz) / vVeinXform.w + vVeinXform.xyz) + 0.5, 0.0).xy;
    vec4 speck = oreLooks[3 * oreIdx], stain = oreLooks[3 * oreIdx + 1];
    oreA = vec4(speck.rgb, vertOre.y);
    oreB = vec4(speck.w, stain.w, 0.0, 0.0);
    oreC = vec4(stain.rgb, 0.0);
    oreD = vec4(oreLooks[3 * oreIdx + 2].rgb, 0.0);
  }

  vein.z = asVeinCut(vein.x, vertPos.xyz); // uniform control flow (derivatives)
  // Relief finer than the mesh: grit, crests and pits on every face, and the veins' seams
  float relief = 0.0;
  if (near > 0.0) relief = vertScale * near * (asRelief(vertPos.xyz + sA.y) + asVeinRelief(sp, vein, oreA, near));
  N = asBump(N, pos, relief); // derivatives in uniform control flow

  vec3 albedo;
  float rough, mat;
  asteroidSurface(vertPos.xyz, detail, ao, sA, sB, vSurfC, albedo, rough, mat);
  if (hasOre) asOre(sp, vein, oreA, oreB, oreC, oreD, detail, near, albedo, rough, mat);
  albedo *= ao;

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(albedo);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(rough);
  setMaterial(mat);
}
