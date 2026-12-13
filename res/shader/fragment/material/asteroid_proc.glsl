#include fragment
#include deferred
#include gamma
#include fdm
#include color
#include math
#include draw_block
#include fade

#define scale (drawScale.x)

// A procedural asteroid drawn as its own mesh (asteroids near the player, the
// showcase); `material/asteroid_proc_instanced` is the belt's. Both shade
// through `asteroidSurface` (include/asteroid_surface.glsl).
#group 1
layout(std140) uniform MaterialParams {
  vec4 surfA;
  vec4 surfB;
  vec4 surfC;
  vec4 oreA;        // see asOre
  vec4 oreB;
  vec4 oreC;
  vec4 oreD;
  vec4 veinXform;   // the mesh in its vein volume: xyz centre, w scale (0: no veins)
};
uniform sampler2D texDiffuse;
uniform sampler3D texVeins;   // AsteroidProcMesh.bakeVeins

#include asteroid_surface

void main() {
  fadeOut();
  vec3 N = normalize(normal);
  float fdmLo, fdmHi, fdmT;
  getFDMParams(fdmLo, fdmHi, fdmT);
  // How close the rock is: 1 while its fine detail spans pixels, 0 once a pixel
  // covers more of it than the detail is wide (then the costly layers are skipped)
  float near = 1.0 - smoothstep(0.004, 0.015, length(fwidth(vertPos.xyz)));
  float detail = asDetail(scale * vertPos.xyz, vertNormal, near, fdmLo, fdmHi, fdmT);
  float ao = uv.x;

  // The rock's veins (AsteroidProcMesh.bakeVeins), read through the mesh's placement
  vec3 sp = vertPos.xyz + vec3(surfA.y, surfA.y * 1.7, surfA.y * 0.6);
  vec3 vein = vec3(1e3, 1.0, 0.0);
  if (veinXform.w > 0.0) vein.xy = texture(texVeins, 0.5 * (asVeinWarp(vertPos.xyz) / veinXform.w + veinXform.xyz) + 0.5).xy;
  vein.z = asVeinCut(vein.x, vertPos.xyz);

  // Relief finer than the mesh: grit, crests and pits on every face, and the veins' seams
  float relief = 0.0;
  if (near > 0.0) relief = scale * near * (asRelief(vertPos.xyz + surfA.y) + asVeinRelief(sp, vein, oreA, near));
  N = asBump(N, pos, relief); // derivatives in uniform control flow

  vec3 albedo;
  float rough, mat;
  asteroidSurface(vertPos.xyz, detail, ao, surfA, surfB, surfC, albedo, rough, mat);
  if (veinXform.w > 0.0) {
    asOre(sp, vein, oreA, oreB, oreC, oreD, detail, near, albedo, rough, mat);
    // Debug (oreB.z, LTHEORY_ASTEROID_VEINDEBUG): red the closeness to a vein, blue in it
    if (oreB.z > 0.5) {
      albedo = vec3(clamp(1.0 - vein.y * 10.0, 0.0, 1.0), 0.0, 1.0 - step(1.0, abs(vein.x)));
      mat = Material_NoShade;
    }
  }
  albedo *= ao;

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(albedo);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(rough);
  setMaterial(mat);
}
