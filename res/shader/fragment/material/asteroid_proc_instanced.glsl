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
uniform sampler3D texVeins;   // the variant's (AsteroidProcMesh.bakeVeins)

in float vertScale;
in float vertJitter;
in vec2 vertOre;
in vec4 vSurfA;
in vec4 vSurfB;
in vec4 vSurfC;
in vec4 vVeinXform;

// The ores' looks by AsteroidOre look index (Config.gen.asteroids.ore.looks, same
// order): the ore mineral's colour (a vein's bulk), the stain's colour and
// strength, the gangue through the veins, and whether the ore is metal
const vec3 ORE_SPECK[7] = vec3[7](vec3(0.66, 0.64, 0.58), vec3(0.50, 0.47, 0.46), vec3(0.56, 0.40, 0.18),
                                  vec3(0.60, 0.44, 0.30), vec3(0.28, 0.55, 0.48), vec3(0.07, 0.06, 0.05),
                                  vec3(0.70, 0.76, 0.82));
const vec4 ORE_STAIN[7] = vec4[7](vec4(0.40, 0.38, 0.34, 0.0), vec4(0.50, 0.22, 0.08, 0.9), vec4(0.15, 0.42, 0.28, 0.8),
                                  vec4(0.48, 0.32, 0.20, 0.6), vec4(0.30, 0.40, 0.32, 0.2), vec4(0.55, 0.46, 0.16, 0.6),
                                  vec4(0.50, 0.55, 0.60, 0.0));
const vec3 ORE_FILL[7] = vec3[7](vec3(0.62, 0.60, 0.56), vec3(0.55, 0.52, 0.47), vec3(0.60, 0.58, 0.53),
                                 vec3(0.55, 0.50, 0.45), vec3(0.60, 0.60, 0.56), vec3(0.58, 0.55, 0.50),
                                 vec3(0.62, 0.68, 0.74));
const float ORE_METAL[7] = float[7](0.0, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0);

void main() {
  vec3 N = normalize(normal);
  float fdmLo, fdmHi, fdmT;
  getFDMParams(fdmLo, fdmHi, fdmT);
  vec3 fdmPos = vertScale * vertPos.xyz;
  // How close the rock is: 1 while its fine detail spans pixels, 0 once a pixel
  // covers more of it than the detail is wide (then the costly layers are skipped)
  float near = 1.0 - smoothstep(0.004, 0.015, length(fwidth(vertPos.xyz)));
  // Gradients taken here, in uniform control flow, for the sampling in the branches
  vec3 gx = dFdx(fdmPos);
  vec3 gy = dFdy(fdmPos);
  vec3 pLo = fdmLo * fdmPos;
  vec4 fdmColor;
  if (near > 0.0) {
    // Blended triplanar at both detail frequencies (see asTriWeights)
    vec3 tw = asTriWeights(vertNormal);
    vec3 pHi = fdmHi * fdmPos;
    vec3 lx = gx * fdmLo, ly = gy * fdmLo, hx = gx * fdmHi, hy = gy * fdmHi;
    vec4 texLo = textureGrad(texDiffuse, pLo.yz, lx.yz, ly.yz) * tw.x
               + textureGrad(texDiffuse, pLo.zx, lx.zx, ly.zx) * tw.y
               + textureGrad(texDiffuse, pLo.xy, lx.xy, ly.xy) * tw.z;
    vec4 texHi = textureGrad(texDiffuse, pHi.yz, hx.yz, hy.yz) * tw.x
               + textureGrad(texDiffuse, pHi.zx, hx.zx, hy.zx) * tw.y
               + textureGrad(texDiffuse, pHi.xy, hx.xy, hy.xy) * tw.z;
    fdmColor = mix(texLo, texHi, fdmT);
  } else {
    // Far: one projection (the normal's dominant axis), the low frequency
    vec3 an = abs(vertNormal);
    vec3 lx = gx * fdmLo, ly = gy * fdmLo;
    if (an.x >= an.y && an.x >= an.z) fdmColor = textureGrad(texDiffuse, pLo.yz, lx.yz, ly.yz);
    else if (an.y >= an.z) fdmColor = textureGrad(texDiffuse, pLo.zx, lx.zx, ly.zx);
    else fdmColor = textureGrad(texDiffuse, pLo.xy, lx.xy, ly.xy);
  }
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
  // Its ore and the variant's veins (AsteroidProcMesh.bakeVeins)
  int oreIdx = int(vertOre.x + 0.5) - 1;
  bool hasOre = oreIdx >= 0 && oreIdx < 7 && vVeinXform.w > 0.0;
  vec3 sp = vertPos.xyz + vec3(sA.y, sA.y * 1.7, sA.y * 0.6);
  vec3 vein = vec3(1e3, 1.0, 0.0);
  vec4 oreA = vec4(0.0);
  vec4 oreB = vec4(0.0);
  vec4 oreC = vec4(0.0);
  vec4 oreD = vec4(0.0);
  if (hasOre) {
    vein.xy = textureLod(texVeins, 0.5 * (asVeinWarp(vertPos.xyz) / vVeinXform.w + vVeinXform.xyz) + 0.5, 0.0).xy;
    oreA = vec4(ORE_SPECK[oreIdx], vertOre.y);
    oreB = vec4(ORE_METAL[oreIdx], ORE_STAIN[oreIdx].w, 0.0, 0.0);
    oreC = vec4(ORE_STAIN[oreIdx].rgb, 0.0);
    oreD = vec4(ORE_FILL[oreIdx], 0.0);
  }

  vein.z = asVeinCut(vein.x, vertPos.xyz); // uniform control flow (derivatives)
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
