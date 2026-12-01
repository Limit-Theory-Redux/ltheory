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

// The ores' looks by AsteroidOre look index (Config.gen.asteroids.ore.looks):
// colour, then metallic, glow, crystals
const vec3 ORE_COLOR[7] = vec3[7](vec3(0.55, 0.53, 0.48), vec3(0.45, 0.20, 0.09), vec3(0.16, 0.36, 0.26),
                                  vec3(0.55, 0.56, 0.58), vec3(0.22, 0.42, 0.30), vec3(0.45, 0.38, 0.16),
                                  vec3(0.60, 0.66, 0.72));
const vec3 ORE_KIND[7] = vec3[7](vec3(0.0, 0.0, 1.0), vec3(1.0, 0.0, 0.0), vec3(1.0, 0.0, 0.0),
                                 vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(0.0, 0.4, 1.0),
                                 vec3(0.0, 0.0, 1.0));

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
  vec2 vein = vec2(1e3, 1.0);
  vec4 oreA = vec4(0.0);
  vec4 oreB = vec4(0.0);
  if (hasOre) {
    vein = textureLod(texVeins, 0.5 * (vertPos.xyz / vVeinXform.w + vVeinXform.xyz) + 0.5, 0.0).xy;
    vec3 k = ORE_KIND[oreIdx];
    oreA = vec4(ORE_COLOR[oreIdx], vertOre.y);
    oreB = vec4(k.x, k.y, 0.0, k.z);
  }

  float relief = 0.0;
  if (near > 0.0) relief = vertScale * near * (asRelief(vertPos.xyz + sA.y) + asVeinRelief(sp, vein, oreA, oreB, near));
  N = asBump(N, pos, relief); // derivatives in uniform control flow

  vec3 albedo;
  float rough, mat;
  asteroidSurface(vertPos.xyz, detail, ao, sA, sB, vSurfC, albedo, rough, mat);
  if (hasOre) asOre(sp, vein, oreA, oreB, detail, near, albedo, rough, mat);
  albedo *= ao;

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(albedo);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(rough);
  setMaterial(mat);
}
