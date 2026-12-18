#include fragment
#include deferred
#include gamma
#include texturing
#include color
#include math
#include noise
#include fog
#include draw_block
#include fade

#define scale (drawScale.x)

// const vec4 paintAttrib = vec4(0.01, 2.0, 0.5, 0.0);
// const vec4 paintColor = vec4(3.0 * 0.1, 3.0 * 0.6, 3.0 * 1.0, 1.0);

#group 1
layout(std140) uniform MaterialParams {
  vec4 paintAttrib;
  vec4 paintColor;
};
uniform sampler2D texDiffuse;
uniform sampler2D texNormal;
uniform sampler2D texSpec;

#define ENABLE_PAINT 1

// A digit as a 3x5 bitmap, rows top to bottom, 3 bits each (hull numbers)
int digitGlyph(int d) {
  if (d == 0) return 31599;
  if (d == 1) return 9362;
  if (d == 2) return 29671;
  if (d == 3) return 29391;
  if (d == 4) return 23497;
  if (d == 5) return 31183;
  if (d == 6) return 31215;
  if (d == 7) return 29330;
  if (d == 8) return 31727;
  return 31695;
}
#define ENABLE_BUMPMAP 1

void main() {
  fadeOut();
  vec3 vn = normalize(vertNormal);
  vec3 N = normalize(normal);

  // Scale triplanar UVs smoothly across Meridian's entity scales (~0.0005 turrets
  // up to ~0.5 stations) so armor panels tile crisply on every model size.
  float safeScale = max(scale, 0.0001);
  float uvScale = 0.60 * clamp(pow(safeScale / 0.015, 0.22), 0.70, 2.80);
  vec3 uvw = uvScale * vertPos.xyz;

  // Sharp, smooth 3-tap triplanar blend weights (eliminates 45-degree chamfer glitches).
  vec3 an = abs(vn);
  vec3 w = an * an;
  w = w * w;
  w /= max(w.x + w.y + w.z, 1e-5);

  vec2 uvX = uvw.zy;
  vec2 uvY = uvw.xz;
  vec2 uvZ = uvw.xy;

  vec3 diff =
      linear(texture(texDiffuse, uvX).xyz) * w.x
    + linear(texture(texDiffuse, uvY).xyz) * w.y
    + linear(texture(texDiffuse, uvZ).xyz) * w.z;

  float specSample =
      texture(texSpec, uvX).x * w.x
    + texture(texSpec, uvY).x * w.y
    + texture(texSpec, uvZ).x * w.z;

  // Multi-scale procedural hull weathering in object space:
  //   1) Macro carbon grime & warm/slate oxidation patches across large hulls
  //   2) Anisotropic flight-axis scorch / space-dust streaks along Z
  //   3) Subtle per-plate alloy tone variation (individual oxidized armor panels)
  //   4) Fine sandblasted micro-grit grain
  //   5) Localized bare-alloy scuffs & bright ridges that catch crisp star glints
  float macroA = smoothNoise(uvw * 0.55 + vec3(3.1, 1.7, 5.3));
  float macroB = smoothNoise(uvw * 1.65 + vec3(11.4, 7.2, 2.9));
  float grime = smoothstep(0.28, 0.76, macroA * 0.60 + macroB * 0.40);

  float streakNoise = smoothNoise(vec3(uvw.x * 3.0, uvw.y * 3.0, uvw.z * 0.40) + vec3(4.2, 9.1, 1.3));
  float streaks = smoothstep(0.42, 0.84, streakNoise) * (0.40 + 0.60 * grime);

  float plateVar = noise(floor(uvw * 1.35));

  float microGrit = smoothNoise(uvw * 11.5 + vec3(17.3, 23.1, 8.7));
  float fineGrain = smoothNoise(uvw * 24.0 + vec3(5.9, 13.7, 31.2));
  float grit = microGrit * 0.62 + fineGrain * 0.38;

  // Exposed scuffed metal on raised / cleaner patches catches crisp starlight glints
  float scuffRaw = smoothNoise(uvw * 4.6 + vec3(2.4, 19.8, 6.1)) * 0.55
                 + fineGrain * 0.45;
  float scuff = smoothstep(0.58, 0.82, scuffRaw) * smoothstep(0.26, 0.50, specSample) * (1.0 - 0.50 * grime);

  // Gritty weathered aerospace alloy roughness:
  //   - Matte panel seams, carbon soot & streaks: 0.80 - 0.96
  //   - Weathered armor plating:                  0.54 - 0.78
  //   - Exposed bare-alloy scuffs & bevel glints: 0.20 - 0.34
  float seamMask = 1.0 - smoothstep(0.18, 0.36, specSample);
  float rough = clamp(0.94 - 0.58 * specSample, 0.34, 0.95);
  rough += 0.16 * grime + 0.10 * streaks + 0.12 * (grit - 0.5) + 0.08 * seamMask - 0.30 * scuff;
  rough = clamp(rough, 0.20, 0.96);

  // Deepen panel seam occlusion, apply carbon grime + subtle warm oxide shift,
  // per-plate tonal drift, sandblasted grain, and brighter exposed alloy scuffs.
  diff *= mix(0.58, 1.08, specSample);
  diff *= mix(0.88, 1.08, plateVar);
  vec3 grimeTint = mix(vec3(0.64, 0.63, 0.61), vec3(0.76, 0.67, 0.58), macroB);
  diff *= mix(vec3(1.0), grimeTint, grime * 0.68);
  diff *= (1.0 - 0.28 * streaks);
  diff *= (0.88 + 0.24 * grit);
  diff = mix(diff, diff * 1.24 + vec3(0.016, 0.017, 0.019), scuff * 0.72);

  // Panel lines: thin grooves on an object-space grid, each face's own two
  // axes (triplanar), panels a little longer along the hull than across.
  // They darken the albedo and, below, dip the normal across each groove.
  vec3 panelCell = vertPos.xyz * vec3(2.2, 2.2, 1.4);
  vec3 gridD = abs(fract(panelCell) - 0.5);      // 0.5 at a groove
  vec3 groove = smoothstep(0.46, 0.49, gridD);   // per axis, 1 on a groove
  // Every other groove along the hull is skipped at random, so panels vary
  float skip = step(0.45, noise(floor(panelCell.zzz * 1.0 + 7.3)));
  groove.z *= skip;
  float panelX = max(groove.z, groove.y);
  float panelY = max(groove.x, groove.z);
  float panelZ = max(groove.x, groove.y);
  float panel = panelX * w.x + panelY * w.y + panelZ * w.z;
  diff *= 1.0 - 0.45 * panel;
  rough = mix(rough, 0.95, panel * 0.6);

#if ENABLE_BUMPMAP
  {
    const float bumpStrength = 1.15;
    vec3 tX = texture(texNormal, uvX).xyz * 2.0 - 1.0;
    vec3 tY = texture(texNormal, uvY).xyz * 2.0 - 1.0;
    vec3 tZ = texture(texNormal, uvZ).xyz * 2.0 - 1.0;
    tX.xy *= bumpStrength;
    tY.xy *= bumpStrength;
    tZ.xy *= bumpStrength;

    // Subtle micro-pitting normal perturbation so starlight breaks across gritty plates.
    float gritBump = (grit - 0.5) * 0.22;
    float gritBump2 = (fineGrain - 0.5) * 0.16;
    tX.xy += vec2(gritBump, gritBump2);
    tY.xy += vec2(gritBump2, -gritBump);
    tZ.xy += vec2(-gritBump, gritBump2);

    // Whiteout triplanar normal blending in object space: zero dFdx/dFdy
    // artifacts on flat polygons and seamless blending across hull chamfers.
    vec3 nX = vec3(vn.x * max(tX.z, 0.05), vn.y + tX.y, vn.z + tX.x);
    vec3 nY = vec3(vn.x + tY.x, vn.y * max(tY.z, 0.05), vn.z + tY.y);
    vec3 nZ = vec3(vn.x + tZ.x, vn.y + tZ.y, vn.z * max(tZ.z, 0.05));
    vec3 objN = normalize(nX * w.x + nY * w.y + nZ * w.z);
    // Each groove's walls face across it
    vec3 grooveSide = sign(fract(panelCell) - 0.5) * groove * 0.35;
    objN = normalize(objN - grooveSide * (1.0 - abs(vn)));
    N = normalize((mWorldIT * vec4(objN, 0.0)).xyz);
  }
#endif

#if ENABLE_PAINT
  if (paintColor.w > 0.001 && paintAttrib.y > 0.01) {
    float paintGloss = paintAttrib.x;
    float paintScale = max(paintAttrib.y, 0.1);
    float paintShape = clamp(paintAttrib.z, 0.0, 1.0);
    float paintPhase = paintAttrib.w;
    float weight = clamp(paintColor.w, 0.0, 1.0);

    vec3 paintLin = linear(clamp(paintColor.xyz, vec3(0.0), vec3(1.5)));

    // Subtle overall weathered hull coat so faction/role identity reads across the hull.
    diff = mix(diff, diff * mix(vec3(1.0), paintLin * 1.85 + vec3(0.18), 0.52), 0.22 * weight * (1.0 - 0.35 * grime));

    // Crisp military/aerospace double-stripe livery aligned along hull axes.
    float zCoord = vertPos.z / paintScale + paintPhase;
    float xCoord = abs(vertPos.x) / (paintScale * 0.65) + paintPhase * 0.5;
    float coord = mix(zCoord, xCoord, paintShape);

    float f = fract(coord);
    float primary = smoothstep(0.02, 0.045, f) * (1.0 - smoothstep(0.16, 0.185, f));
    float pinstripe = smoothstep(0.21, 0.225, f) * (1.0 - smoothstep(0.245, 0.26, f));
    float stripeMask = clamp(primary + 0.85 * pinstripe, 0.0, 1.0);

    // Chip and weather paint inside panel grooves, grime patches, and bare-metal scuffs.
    float wear = smoothstep(0.14, 0.46, specSample) * (1.0 - 0.55 * scuff) * (1.0 - 0.30 * grime);
    float alpha = stripeMask * weight * mix(0.30, 1.0, wear);

    vec3 paintedDiff = (diff * 0.48 + vec3(0.04)) * (0.35 + 1.55 * paintLin);
    paintedDiff *= (1.0 - 0.18 * grime);
    diff = mix(diff, paintedDiff, alpha * 0.86);

    // Military satin/matte paint roughness rather than glossy lacquer.
    float paintRough = clamp(paintGloss + 0.22 + 0.14 * grime - 0.10 * scuff, 0.42, 0.90);
    rough = mix(rough, paintRough, alpha);
  }
#endif

  // Hull number: two digits on each flank near the bow, from the paint's
  // phase (a ship's hull has one of 1 or more, each its own: ShipModels),
  // stencilled in the paint colour, worn like the rest of the paint
#if ENABLE_PAINT
  if (paintColor.w > 0.001 && w.x > 0.7 && paintAttrib.w >= 1.0) {
    // 3x5 cells per digit, the two digits side by side along the hull,
    // reading left to right from either side
    vec2 q = vec2(-vertPos.z - 0.55, vertPos.y + 0.12) / 0.15;
    if (vertPos.x < 0.0) q.x = 7.0 - q.x;
    if (q.x >= 0.0 && q.x < 7.0 && q.y >= 0.0 && q.y < 5.0) {
      int digitIndex = q.x < 3.5 ? 0 : 1;
      float lx = q.x - (digitIndex == 0 ? 0.0 : 4.0);
      if (lx >= 0.0 && lx < 3.0) {
        int number = int(mod(floor(fract(paintAttrib.w) * 9973.0), 100.0));
        int digit = digitIndex == 0 ? number / 10 : number - (number / 10) * 10;
        int row = 4 - int(q.y);
        int bit = 14 - (row * 3 + int(lx));
        float on = float((digitGlyph(digit) >> bit) & 1);
        vec2 inCell = fract(vec2(lx, q.y));
        on *= step(0.08, inCell.x) * step(inCell.x, 0.92) * step(0.08, inCell.y) * step(inCell.y, 0.92);
        vec3 stencil = linear(clamp(paintColor.xyz, vec3(0.0), vec3(1.5))) * 0.8 + vec3(0.05);
        diff = mix(diff, stencil * (0.8 + 0.2 * grit), on * 0.85 * (1.0 - 0.5 * scuff));
      }
    }
  }
#endif

  vec3 c = diff;
  c *= 2.85 * radians(360.0);
  c *= uv.x;

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(c);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(rough);
  setMaterial(Material_Metal);
}
