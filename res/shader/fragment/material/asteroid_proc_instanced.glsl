#include fragment
#include deferred
#include gamma
#include math
#include asteroid_instance
#include dither

// Procedural asteroids in belts and rings (vertex/wvp_instanced_asteroid): the
// variant's surface comes from the draw, each rock jitters its tint a little.
#group 1
uniform sampler3D texVeins;   // the variant's (AsteroidProcMesh.bakeVeins)
uniform sampler3D texNoise;   // GroundNoise

#include asteroid_surface

in float vertScale;
in float vertJitter;
in vec3 vertView;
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
  float ao = uv.x;
  vec3 px = dFdx(vertPos), py = dFdy(vertPos);
  vec3 wx = dFdx(pos), wy = dFdy(pos);

  vec4 sB = vSurfB;
  sB.rgb *= 1.0 + 0.12 * vertJitter * vec3(1.0, 0.8, 0.6);
  // Each rock its own stretch of the variant's pattern
  vec4 sA = vSurfA;
  sA.y += 37.0 * (vertJitter + 1.0);

  // Its ore, in the variant's veins (AsteroidProcMesh.bakeVeins)
  int oreIdx = int(vertOre.x + 0.5) - 1;
  AsOre ore = AsOre(vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0), vVeinXform);
  if (oreIdx >= 0 && oreIdx < AS_ORE_LOOKS) {
    vec4 speck = oreLooks[3 * oreIdx], stain = oreLooks[3 * oreIdx + 1];
    ore.a = vec4(speck.rgb, vertOre.y);
    ore.b = vec4(speck.w, stain.w, 0.0, 0.0);
    ore.c = vec4(stain.rgb, 0.0);
    ore.d = vec4(oreLooks[3 * oreIdx + 2].rgb, 0.0);
  }

  float metres = vertScale * surfD.w;
  vec3 n = normalize(vertNormal);
  vec3 view = normalize(vertView);
  float away = length(eye - pos) / vertScale;
  AsSurface s = asteroidSurface(vertPos, n, px, py, view, away, metres, ao, sA, sB, vSurfC, surfD, surfE, ore,
                                asStoneCell(metres), 7);

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(s.albedo * ao);
  setAlpha(1.0);
  setDepth();
  setNormal(asToWorld(normalize(normal), n, s.n, px, py, wx, wy));
  setRoughness(s.rough);
  setMaterial(s.material);
}
