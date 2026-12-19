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

// For ship armor, paintAttrib stores half-beam, half-length, finish family and wear phase.

#group 1
layout(std140) uniform MaterialParams {
  vec4 paintAttrib;
  vec4 paintColor;
  float shipReflectance; // positive for ship armor and fittings
};
uniform sampler2D texDiffuse;
uniform sampler2D texNormal;
uniform sampler2D texSpec;

#define ENABLE_PAINT 1

// Loft coordinates come from MeshBuilder. The transverse coordinate follows
// the chines through changes of section. Distances along the keel use the
// ship's dimensions, so joints stay at the same station on a resized hull.
float shipLine(float d, float width) {
  float aa = max(0.0001, fwidth(d) * 0.65);
  return (1.0 - smoothstep(width - aa, width + aa, abs(d))) * min(1.0, width * 1.6 / aa);
}

// Clipped corners on inspection covers and recessed service channels.
float accessCover(vec2 p, vec2 halfSize, float clip) {
  vec2 q = abs(p) - halfSize;
  return max(max(q.x, q.y), (q.x + q.y + clip) * 0.7071);
}

void shipMetal(vec3 vn, vec3 w, vec3 uvw, vec3 texel, float specSample) {
  bool armor = paintAttrib.w >= 1.0;
  int family = armor ? int(paintAttrib.z) : 0;
  bool wing = uv.y < -2.5;
  bool profile = uv.y < -0.5;
  float across = uv.y + (wing ? 4.0 : 2.0);
  float edge = min(across, 1.0 - across);
  float x = abs(vertPos.x) / max(paintAttrib.x, 0.01);
  float z = vertPos.z / max(paintAttrib.y, 0.01);
  float run = wing ? x : z;

  // Stagger the breaks at the nose cap, weapon bed, intake and engine
  // bulkhead. A dogleg lets the seam clear the inspection panel.
  float jog = clamp((0.26 - edge) * 0.34, 0.0, 0.046);
  float joint = min(abs(z + 0.72 + jog), abs(z + 0.41 - jog));
  joint = min(joint, min(abs(z - 0.09 + 0.065 * x), abs(z - 0.64 - jog)));
  if (wing) joint = min(abs(x - 0.83 - jog), abs(x - 1.13 + jog));
  float hatch = accessCover(vec2(run, across) - (wing ? vec2(0.98, 0.46) : vec2(0.39, 0.51)),
      wing ? vec2(0.092, 0.22) : vec2(0.166, 0.30), 0.055);
  // Restrict service slots to the outward shoulders. Using both sides
  // of every facet would duplicate a long black slit across the bow.
  float slotZ = family == 3 ? -0.26 : (family == 8 ? -0.83 : -0.54);
  float channel = accessCover(vec2(run - slotZ, across - 0.19), vec2(0.071, 0.044), 0.021);
  float seam = max(shipLine(joint, 0.0025), shipLine(hatch, 0.004));
  float rim = shipLine(hatch + 0.012, 0.003);
  float lip = shipLine(edge, 0.022);
  float fastener = shipLine(edge - 0.095, 0.019) * shipLine(joint - 0.014, 0.0045);
  float recess = profile ? max(seam, fastener) : 0.0;
  float cavity = profile && abs(vn.x) > 0.35 ? 1.0 - smoothstep(-0.008, 0.003, channel) : 0.0;

  // Broad oxide stains span neighboring plates. Fine abrasions trail
  // aft, with paint loss concentrated on lips and near the hot section.
  vec3 p = vertPos + vec3(0.0, 2.71, paintAttrib.w * 7.0);
  float oxide = smoothNoise(p * 2.3);
  float streak = smoothNoise(p * vec3(36.0, 36.0, 4.0));
  float grit = smoothNoise(p * 52.0);
  float alloy = dot(texel, vec3(0.30, 0.58, 0.12));
  float brushed = clamp((alloy - 0.17) * 0.67 + (specSample - 0.45) * 0.21, -0.19, 0.22);
  float grime = smoothstep(0.29, 0.84, 0.36 * oxide + 0.39 * streak + 0.25 * grit);
  float heat = smoothstep(0.47, 0.94, z + 0.19 * (streak - 0.5));
  float wear = smoothstep(0.55, 0.81, 0.53 * grit + 0.32 * streak + 0.15 * specSample);
  vec3 iron = vec3(0.18, 0.20, 0.22);
  vec3 plate = vec3(0.46, 0.48, 0.49);
  vec3 bronze = vec3(0.64, 0.36, 0.15);
  vec3 paint = linear(paintColor.rgb);
  vec3 c = vec3(0.255, 0.27, 0.29);
  float accent = 0.0;
  float pin = 0.0;
  if (armor) {
    // Bare alloys, fired ceramic, dark carbon and worn enamel. Paint
    // follows the hardware of each family, with exposed metal between.
    if (family == 1) {
      float blade = x - (0.21 + 0.44 * z);
      accent = shipLine(blade, 0.062) * smoothstep(-0.54, -0.20, z);
      pin = shipLine(blade - 0.107, 0.009) * smoothstep(-0.18, 0.01, z);
      if (wing) accent = smoothstep(0.86, 1.27, x) * smoothstep(0.06, 0.13, edge);
      c = mix(plate, vec3(0.67, 0.63, 0.54), 0.52);
    } else if (family == 2) {
      c = mix(iron, plate, 0.56);
      float prow = x - 0.31 - z * 0.25;
      pin = shipLine(prow, 0.014) * (1.0 - smoothstep(-0.31, 0.15, z));
      accent = smoothstep(0.42, 0.46, z - 0.21 * x) * smoothstep(0.48, 0.65, x);
    } else if (family == 3) {
      c = vec3(0.52, 0.45, 0.33);
      accent = max(1.0 - smoothstep(-0.71, -0.66, z), smoothstep(0.84, 0.90, x));
      pin = shipLine(z + 0.60, 0.014);
      if (x > 0.44 && z < -0.70) c = iron;
    } else if (family == 4) {
      c = mix(iron, vec3(0.46, 0.27, 0.18), 0.38);
      float claw = z + x * 0.81 - 0.43;
      accent = max(shipLine(claw, 0.064), shipLine(claw - 0.156, 0.019));
    } else if (family == 5) {
      c = mix(plate, vec3(0.39, 0.55, 0.53), 0.24);
      pin = max(shipLine(z + 0.33, 0.014), shipLine(z - 0.56, 0.011));
      accent = wing ? smoothstep(0.17, 0.24, edge) : smoothstep(0.68, 0.80, x);
    } else if (family == 6) {
      c = mix(iron, plate, 0.61);
      float runway = abs(x - 0.58);
      pin = shipLine(runway - 0.20, 0.012);
      accent = shipLine(runway - 0.255, 0.03) * smoothstep(-0.9, -0.55, z);
    } else if (family == 7) {
      c = vec3(0.145, 0.16, 0.19);
      accent = shipLine(z - 0.79 * x + 0.18, 0.016) * smoothstep(0.67, 0.86, x);
    } else {
      c = vec3(0.30, 0.355, 0.40);
      pin = shipLine(x - 0.26, 0.018);
      accent = shipLine(x - 0.51, 0.048) * (1.0 - smoothstep(-0.40, 0.06, z));
    }
    if (profile) {
      float sill = smoothstep(0.72, 0.97, abs(vn.x)) * (1.0 - smoothstep(0.23, 0.26, across));
      c = mix(c, iron * 0.58, sill);
      c *= 1.0 - 0.23 * (1.0 - smoothstep(-0.01, 0.0, hatch));
    }
    c = mix(c, 0.58 * paint + vec3(0.055), accent * (0.82 - 0.57 * wear));
    c = mix(c, bronze, pin * (0.92 - 0.62 * wear));
  } else {
    c = mix(c, paint, 0.22 * paintColor.w);
  }
  c *= (0.98 + brushed + 0.17 * (grit - 0.5)) * (1.0 - 0.32 * grime);
  c *= mix(vec3(1.0), vec3(0.60, 0.49, 0.40), heat * (0.63 + 0.36 * streak));
  float deposit = profile ? 1.0 - smoothstep(0.0, 0.048, min(joint, abs(hatch))) : 0.0;
  c *= 1.0 - 0.31 * deposit * (0.42 + streak);
  c *= 1.0 - 0.74 * max(cavity, recess);
  if (profile) c += (lip * 0.25 + rim * 0.20) * (0.45 + wear) * (1.0 - recess);

  vec2 nx = texture(texNormal, uvw.zy).xy * 2.0 - 1.0;
  vec2 ny = texture(texNormal, uvw.xz).xy * 2.0 - 1.0;
  vec2 nz = texture(texNormal, uvw.xy).xy * 2.0 - 1.0;
  vec3 detail = w.x * vec3(0.0, nx.yx) + w.y * vec3(ny.x, 0.0, ny.y) + w.z * vec3(nz, 0.0);
  float rough = 0.48 + grime * 0.22 - specSample * 0.19 - wear * 0.10;
  vec3 n = normalize(vn + detail * 0.68 + vec3(streak - 0.5, grit - 0.5, 0.0) * 0.084);
  // Object-space surface gradient of the panel relief. Use the same
  // filtered masks as the color so narrow seams fade with distance.
  float depth = 0.0035 * recess + 0.006 * cavity - (profile ? 0.0016 * lip : 0.0);
  vec3 dx = dFdx(vertPos.xyz), dy = dFdy(vertPos.xyz);
  vec3 tx = cross(dy, vn), ty = cross(vn, dx);
  float area = dot(dx, tx);
  vec3 slope = (tx * dFdx(depth) + ty * dFdy(depth)) * sign(area) / max(abs(area), 1e-9);
  n = normalize(n + slope / (1.0 + 2.5 * length(slope)));
  // Nozzle finishes from Frame:drive. The outer surfaces range from
  // blued steel to machined edges (2..3). Inside the bell (4..5) the
  // liner picks up heat discoloration, then carbon toward the throat.
  if (uv.y >= 2.0) {
    float polished = clamp(uv.y - 2.0, 0.0, 1.0);
    vec3 steel = mix(vec3(0.26, 0.25, 0.25), vec3(1.24, 1.29, 1.33), polished);
    if (uv.y >= 4.0) {
      float axial = uv.y - 4.0;
      float temper = smoothstep(0.03, 0.43, axial + (streak - 0.5) * 0.21);
      steel = mix(vec3(1.02, 0.69, 0.43), vec3(0.42, 0.55, 0.72), temper);
      steel *= 1.0 - smoothstep(0.32, 1.18, axial) * 0.79;
      polished = 0.68 - 0.57 * axial;
    }
    c = steel * (0.95 + brushed + 0.22 * streak - 0.35 * grime);
    rough = 0.61 - 0.34 * polished + 0.085 * grit;
  }
  setAlbedo(c * shipReflectance * uv.x);
  setAlpha(1.0);
  setDepth();
  setNormal(normalize((mWorldIT * vec4(n, 0.0)).xyz));
  setRoughness(clamp(rough + recess * 0.20, 0.24, 0.83));
  setMaterial(Material_Ship);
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
  if (shipReflectance > 0.0) uvScale = 1.25;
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

  if (shipReflectance > 0.0) {
    shipMetal(vn, w, uvw, diff, specSample);
    FRAGMENT_CORRECT_DEPTH;
    return;
  }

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
