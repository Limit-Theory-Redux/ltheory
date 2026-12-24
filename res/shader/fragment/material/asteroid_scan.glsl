#include fragment
#include math
#include material_id
#include draw_block
#include fade

#define scale (drawScale.x)
#define ground (drawUser[0].x)    // how fine the ground is, by the Asteroid Detail setting
#define strength (drawUser[0].y)  // how far the look has come over the rock, 0..1

// The scan look of a rock (RockScanLayer), drawn over the lit rock on its own mesh: it dims the rock's light, so
// its form still reads, and adds the light of its ore. That is the very ore the rock shows (`asteroidSurface`) and
// the veins behind it (`asVeinLight`), all as bright as what a laser takes for hitting the rock there. Drawn with
// alpha blending (its light over how much it dims).
#group 1
layout(std140) uniform MaterialParams {
  vec4 surfA;       // the rock's own (material/asteroid_proc)
  vec4 surfB;
  vec4 surfC;
  vec4 surfD;
  vec4 surfE;
  vec4 oreA;
  vec4 oreB;
  vec4 oreC;
  vec4 oreD;
  vec4 veinXform;
  vec4 own;
  vec4 look;        // rgb the ore's light, w how much of the rock's own light is taken away
  vec4 scan;        // x how many spots, y the cosine a laser takes its all within, z the light where it takes little
  vec4 scanSpots[24];
};
uniform sampler3D texVeins;   // AsteroidProcMesh.bakeVeins
uniform sampler3D texNoise;   // GroundNoise

#include asteroid_surface
#include asteroid_scan

void main() {
  fadeOut();
  vec3 px = dFdx(vertPos), py = dFdy(vertPos);
  float metres = scale * surfD.w;
  vec3 n = normalize(vertNormal);
  vec3 view = normalize(transpose(mat3(mWorld)) * (eye - pos));

  // It comes over the rock as a soft front, from the near side on
  vec3 dir = normalize(vertPos + vec3(0.0, 1e-5, 0.0));
  float front = 1.35 * strength - (0.5 - 0.5 * dot(dir, view));
  float cover = smoothstep(0.0, 0.35, front);
  if (cover <= 0.0) discard;

  AsOre ore = AsOre(oreA, oreB, oreC, oreD, veinXform);
  vec4 sA = vec4(ground, surfA.yzw);
  vec4 sB = surfB;
  if (own.y > 0.5) asOwn(sA, sB, own.x, 0.12);
  float away = length(eye - pos) / scale;
  float ao = uv.x;
  AsSurface s = asteroidSurface(vertPos, n, px, py, view, away, metres, ao, sA, sB, surfC, surfD, surfE, ore,
                                asStoneCell(metres), 7);

  float foot = max(max(length(px), length(py)), 1e-7);
  uint salt = uint(max(sA.y, 0.0) * 64.0) * 16u + 40u;
  float deep = asVeinLight(vertPos, n, view, veinXform, max(0.009, 1.5 * foot), salt);
  // The ground it shines through keeps its relief: bright stone lets more through, hollows less, and stones
  // lying on it show by their sides
  float tone = clamp(lum(s.albedo) / max(lum(surfB.rgb) * surfB.w, 1e-3), 0.45, 1.6);
  float facing = clamp(dot(s.n, view), 0.0, 1.0);
  float relief = mix(0.25, 1.0, facing * facing) * mix(0.45, 1.0, ao);
  deep *= tone * relief;
  // The ore in the ground: brightest in the seams, the specks strewn beside them fainter the farther off, each
  // with the grain it is seen with
  float off = asVeinOff(vertPos, veinXform);
  float near = mix(0.22, 1.0, exp(-off * off / (0.022 * 0.022)));
  float grain = clamp(1.3 * lum(s.albedo) / max(lum(oreA.rgb), 1e-3), 0.3, 1.25);
  float shows = 0.8 * s.ore * near * grain * relief;

  float share = asScanShare(dir, scanSpots, int(scan.x), scan.y);
  float gain = mix(scan.z, 1.0, share * share);
  // The front itself, a breath of light in the ore it passes
  gain *= 1.0 + 2.4 * cover * (1.0 - cover);
  // Light from further in comes through the stone deeper in colour
  vec3 light = (look.rgb * look.rgb * (0.42 * deep) + look.rgb * shows) * gain;

  float hide = look.w * cover;
  outColor = vec4(light * cover / max(hide, 1e-3), hide);
}
