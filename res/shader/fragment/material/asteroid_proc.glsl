#include fragment
#include deferred
#include gamma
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
  vec4 surfD;
  vec4 surfE;
  vec4 oreA;        // see asOre
  vec4 oreB;
  vec4 oreC;
  vec4 oreD;
  vec4 veinXform;   // the mesh in its vein volume: xyz centre, w scale (0: no veins)
  vec4 own;         // x its own number (asOwn), where y is 1: a field's rock
  vec4 scan;        // the scan view (asScanLight): x how many spots, y the cosine a laser takes its all within
  vec4 scanSpots[24];
};
uniform sampler3D texVeins;   // AsteroidProcMesh.bakeVeins
uniform sampler3D texNoise;   // GroundNoise

#include asteroid_surface

void main() {
  fadeOut();
  float ao = uv.x;
  vec3 px = dFdx(vertPos), py = dFdy(vertPos);
  vec3 wx = dFdx(pos), wy = dFdy(pos);
  float metres = scale * surfD.w;
  vec3 n = normalize(vertNormal);
  AsOre ore = AsOre(oreA, oreB, oreC, oreD, veinXform);
  vec3 view = normalize(transpose(mat3(mWorld)) * (eye - pos));
  vec4 sA = vec4(drawUser[0].x, surfA.yzw);  // how fine, by the setting now
  vec4 sB = surfB;
  // As the field drew it before it was a mesh of its own
  if (own.y > 0.5) asOwn(sA, sB, own.x, 0.12);
  float away = length(eye - pos) / scale;
  AsSurface s = asteroidSurface(vertPos, n, px, py, view, away, metres, ao, sA, sB, surfC, surfD, surfE, ore,
                                asStoneCell(metres), 7);
  // Debug (oreB.z, LTHEORY_ASTEROID_VEINDEBUG): red the closeness to a vein, blue in it
  if (oreB.z > 0.5 && veinXform.w > 0.0) {
    vec2 vein = asVein(vertPos, veinXform);
    s.albedo = vec3(clamp(1.0 - vein.y * 10.0, 0.0, 1.0), 0.0, 1.0 - step(1.0, abs(vein.x)));
    s.material = Material_NoShade;
  }

  // The scan view, drawn over the rock from its near side to its rim as drawUser[0].y goes from 0 to 1
  float scanned = drawUser[0].y;
  if (scanned > 0.0) {
    vec3 dir = normalize(vertPos + vec3(0.0, 1e-5, 0.0));
    float front = 1.05 * scanned - (0.5 - 0.5 * dot(dir, view));
    if (front > 0.0) {
      float share = asScanShare(dir, scanSpots, int(scan.x), scan.y);
      s.albedo = asScanLight(vertPos, n, px, py, view, ao, veinXform, share, uint(max(surfA.y, 0.0) * 64.0) * 16u + 40u);
      s.albedo += kScanDim * (1.0 - smoothstep(0.0, 0.04, front)) * (1.0 - smoothstep(0.9, 1.0, scanned));
      s.material = Material_NoShade;
      ao = 1.0;
    }
  }

  setAlbedo(s.albedo * ao);
  setAlpha(1.0);
  setDepth();
  setNormal(asToWorld(normalize(normal), n, s.n, px, py, wx, wy));
  setRoughness(s.rough);
  setMaterial(s.material);
}
