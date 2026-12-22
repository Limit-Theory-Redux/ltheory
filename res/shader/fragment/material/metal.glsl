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

#group 1
layout(std140) uniform MaterialParams {
  vec4 paintAttrib;
  vec4 paintColor;
  vec3 diffuseTint;
  float shipReflectance; // positive for ship armor and fittings
};
uniform sampler2D texDiffuse;
uniform sampler2D texNormal;
uniform sampler2D texSpec;

#define ENABLE_PAINT 1

// -- Ship hulls ---------------------------------------------------------------
// Everything below is laid out on the hull itself (its loft coordinates and
// its dimensions), not tiled over it, and every pattern fades out before it
// gets finer than the pixels that show it.

float shipHash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

float shipHash(vec3 p) {
  p = fract(p * 0.1031);
  p += dot(p, p.zyx + 31.32);
  return fract((p.x + p.y) * p.z);
}

float shipNoise(vec3 p) {
  vec3 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(shipHash(i), shipHash(i + vec3(1.0, 0.0, 0.0)), f.x),
                 mix(shipHash(i + vec3(0.0, 1.0, 0.0)), shipHash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
             mix(mix(shipHash(i + vec3(0.0, 0.0, 1.0)), shipHash(i + vec3(1.0, 0.0, 1.0)), f.x),
                 mix(shipHash(i + vec3(0.0, 1.0, 1.0)), shipHash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}

// Noise of `freq` cells a mesh unit (along the finest of `stretch`'s axes), easing to
// its mean as the cells shrink toward a pixel (`px` mesh units): grain that
// would otherwise shimmer and read as pixels at a distance.
float bandNoise(vec3 p, vec3 stretch, float freq, float px) {
  float keep = 1.0 - smoothstep(0.16, 0.48, freq * px);
  if (keep <= 0.0) return 0.5;
  return mix(0.5, shipNoise(p * stretch * freq), keep);
}

// How far the fragment is from where d is zero, in pixels, for a d that
// changes steadily across the surface.
float pixelsFrom(float d) {
  return abs(d) / max(length(vec2(dFdx(d), dFdy(d))), 1e-7);
}

// A line `width` pixels to each side of d = 0. One thinner than a pixel
// fades instead of breaking up.
float pixelLine(float d, float width) {
  return clamp(width + 0.5 - pixelsFrom(d), 0.0, min(1.0, 2.0 * width));
}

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

// Plating in running bond: rows of plates of uneven length, each row offset
// from the next. `q` is in plates along x and rows along y.
// Returns x: the distance to the plate's nearer end, in plates, y: its hash,
// z: the position along it, 0 at its fore end to 1 aft.
vec3 shipPlates(vec2 q, float seed) {
  float row = floor(q.y);
  float x = q.x + shipHash(vec2(row, seed)) * 13.0;
  float i = floor(x);
  float fore = i + (shipHash(vec2(i, row + seed)) - 0.5) * 0.58;
  float aft = i + 1.0 + (shipHash(vec2(i + 1.0, row + seed)) - 0.5) * 0.58;
  if (x < fore) {
    aft = fore;
    i -= 1.0;
    fore = i + (shipHash(vec2(i, row + seed)) - 0.5) * 0.58;
  } else if (x > aft) {
    fore = aft;
    i += 1.0;
    aft = i + 1.0 + (shipHash(vec2(i + 1.0, row + seed)) - 0.5) * 0.58;
  }
  return vec3(min(x - fore, aft - x), shipHash(vec2(i + 0.37, row * 1.7 + seed)), (x - fore) / (aft - fore));
}

// For ship armor, paintAttrib holds half-beam, half-length, finish family and
// 1 + wear phase; for the hull's fittings half-beam, half-length and -1.
void shipMetal(vec3 vn, vec3 w, vec3 uvw, vec3 texel, float specSample) {
  bool armor = paintAttrib.w >= 1.0;
  bool sized = armor || paintAttrib.z < 0.0; // paintAttrib.xy are the hull's
  int family = armor ? int(paintAttrib.z) : 0;
  float seed = fract(paintAttrib.w) * 61.0 + paintAttrib.z * 7.0;
  bool wing = uv.y < -2.5;
  bool profile = uv.y < -0.5;
  bool fitting = uv.y >= 2.0; // the drive's machined parts, with finish codes
  float across = uv.y + (wing ? 4.0 : 2.0);
  float edge = min(across, 1.0 - across);
  float x = abs(vertPos.x) / max(paintAttrib.x, 0.01);
  float z = vertPos.z / max(paintAttrib.y, 0.01);
  float run = wing ? x : z;
  // A pixel, in mesh units
  float px = max(length(dFdx(vertPos)), length(dFdy(vertPos)));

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

  // The plates between the joints. On the lofts they follow the chines, a
  // couple of strakes to a facet; on the other parts they lie in the face.
  // Port mirrors starboard: the plating was designed, unlike the wear on it.
  vec2 q;
  float rows = 0.0;
  if (profile) {
    rows = wing ? 3.0 : 2.0;
    q = vec2(run * (wing ? 5.0 : clamp(3.4 * paintAttrib.y, 6.0, 15.0)), across * rows);
  } else {
    vec3 an = abs(vn);
    vec3 side = vec3(abs(vertPos.x), vertPos.yz);
    vec2 face = an.y >= an.x && an.y >= an.z ? side.zx : (an.x >= an.z ? side.zy : side.xy);
    q = face * vec2(2.3, 4.3);
  }
  float facet = seed + dot(floor(vec3(abs(vn.x), vn.yz) * 2.0 + 0.5), vec3(1.0, 5.0, 17.0));
  vec3 plate = shipPlates(q, facet);
  // The strake's edge: not the facet's own, where the lip already runs
  float strake = rows > 0.0 ? q.y - clamp(floor(q.y + 0.5), 1.0, rows - 1.0) : fract(q.y + 0.5) - 0.5;
  float fine = fitting ? 0.0 : 1.0;
  float butt = fine * max(pixelLine(plate.x, 0.0030 / px), pixelLine(strake, 0.0030 / px));
  // How near the plate's edge, 1 on it, where handling wears the coat first
  float worn = fine * (1.0 - smoothstep(0.002, 0.020, min(pixelsFrom(plate.x), pixelsFrom(strake)) * px));
  if (profile) worn = max(worn, 1.0 - smoothstep(0.004, 0.030, pixelsFrom(edge) * px));
  float tone = plate.y;
  float kind = fract(plate.y * 91.7 + 0.31);
  float sheen = fract(plate.y * 37.3 + 0.77);
  // One plate in sixteen is a louvred service panel, one in fourteen was
  // replaced and never painted to match. On the armor, a strake in four
  // carries the hull's darker second coat from stem to stern.
  float inset = smoothstep(0.10, 0.14, plate.x) * smoothstep(0.16, 0.22, abs(strake));
  float service = fine * step(0.94, kind) * inset;
  float primer = fine * step(kind, 0.07);
  float second = armor && profile ? step(0.74, shipHash(vec2(floor(q.y) + 3.0, facet))) : 0.0;
  float slatAt = plate.z * (7.0 + floor(sheen * 8.0));
  float slatPx = max(fwidth(slatAt), 1e-5);
  float slat = clamp((abs(fract(slatAt) - 0.5) - 0.25) / slatPx + 0.5, 0.0, 1.0);
  slat = mix(0.5, slat, 1.0 - smoothstep(0.25, 0.60, slatPx)) * service;

  // Broad oxide stains span neighboring plates. Fine abrasions trail
  // aft, with paint loss concentrated on lips and near the hot section.
  vec3 p = vertPos + vec3(0.0, 2.71, seed);
  float cloud = 0.62 * shipNoise(p * 0.85) + 0.38 * shipNoise(p * 2.3 + 11.0);
  float mottle = bandNoise(p + 3.7, vec3(1.0), 7.5, px);
  float streak = bandNoise(p, vec3(1.0, 1.0, 0.11), 34.0, px);
  float trail = bandNoise(p + 9.1, vec3(1.0, 1.0, 0.045), 21.0, px);
  float grit = bandNoise(p, vec3(1.0), 46.0, px);
  float dust = bandNoise(p + 5.3, vec3(1.0), 120.0, px);
  float alloy = dot(texel, vec3(0.30, 0.58, 0.12));
  float brushed = clamp((alloy - 0.17) * 0.52 + (specSample - 0.45) * 0.16, -0.15, 0.17);
  float grime = smoothstep(0.30, 0.82, 0.40 * cloud + 0.34 * streak + 0.26 * mottle);
  // Dirt washed out of a butt joint, trailing aft across the plate behind it
  float leak = profile && !wing ? pow(1.0 - plate.z, 3.0) * smoothstep(0.42, 0.74, trail) : 0.0;
  float heat = sized ? smoothstep(0.47, 0.94, z + 0.19 * (streak - 0.5)) : 0.0;
  // Raiders and working hulls are scuffed, the stealth coat is kept whole
  float care = family == 4 ? 1.0 : (family == 3 ? 0.85 : (family == 7 ? 0.25 : (armor ? 0.55 : 0.70)));
  // The coat rubs through along a plate's edges, in a line the grain
  // breaks up, and flecks off here and there in between.
  float rubbed = worn * smoothstep(0.38, 0.72, 0.55 * grit + 0.45 * dust) * (0.35 + 0.65 * care);
  float fleck = smoothstep(0.78, 0.85, 0.60 * dust + 0.40 * grit) * care;
  float chip = fine * clamp(0.75 * rubbed + fleck, 0.0, 1.0);
  float wear = smoothstep(0.55, 0.81, 0.53 * grit + 0.32 * streak + 0.15 * specSample);

  vec3 iron = vec3(0.18, 0.20, 0.22);
  vec3 plating = vec3(0.46, 0.48, 0.49);
  vec3 bronze = vec3(0.64, 0.36, 0.15);
  vec3 bare = vec3(0.46, 0.47, 0.49);
  vec3 paint = linear(paintColor.rgb);
  vec3 c = vec3(0.34, 0.36, 0.385);
  float accent = 0.0;
  float pin = 0.0;
  // Enamel over alloy on the armor; the fittings are bare, darker alloy
  float metal = armor ? 0.24 : 0.82;
  float rough = armor ? 0.50 : 0.40;
  if (armor) {
    // Bare alloys, fired ceramic, dark carbon and worn enamel. Paint
    // follows the hardware of each family, with exposed metal between.
    if (family == 1) {
      float blade = x - (0.21 + 0.44 * z);
      accent = shipLine(blade, 0.062) * smoothstep(-0.54, -0.20, z);
      pin = shipLine(blade - 0.107, 0.009) * smoothstep(-0.18, 0.01, z);
      if (wing) accent = smoothstep(0.86, 1.27, x) * smoothstep(0.06, 0.13, edge);
      c = mix(plating, vec3(0.67, 0.63, 0.54), 0.52);
    } else if (family == 2) {
      c = mix(iron, plating, 0.56);
      float prow = x - 0.31 - z * 0.25;
      pin = shipLine(prow, 0.014) * (1.0 - smoothstep(-0.31, 0.15, z));
      accent = smoothstep(0.42, 0.46, z - 0.21 * x) * smoothstep(0.48, 0.65, x);
      metal = 0.42;
    } else if (family == 3) {
      c = vec3(0.52, 0.45, 0.33);
      accent = max(1.0 - smoothstep(-0.71, -0.66, z), smoothstep(0.84, 0.90, x));
      pin = shipLine(z + 0.60, 0.014);
      if (x > 0.44 && z < -0.70) c = iron;
      metal = 0.16;
      rough = 0.60;
    } else if (family == 4) {
      c = mix(iron, vec3(0.46, 0.27, 0.18), 0.38);
      float claw = z + x * 0.81 - 0.43;
      accent = max(shipLine(claw, 0.064), shipLine(claw - 0.156, 0.019));
      metal = 0.36;
      rough = 0.57;
    } else if (family == 5) {
      c = mix(plating, vec3(0.39, 0.55, 0.53), 0.24);
      pin = max(shipLine(z + 0.33, 0.014), shipLine(z - 0.56, 0.011));
      accent = wing ? smoothstep(0.17, 0.24, edge) : smoothstep(0.68, 0.80, x);
      rough = 0.44;
    } else if (family == 6) {
      c = mix(iron, plating, 0.61);
      float runway = abs(x - 0.58);
      pin = shipLine(runway - 0.20, 0.012);
      accent = shipLine(runway - 0.255, 0.03) * smoothstep(-0.9, -0.55, z);
      metal = 0.42;
    } else if (family == 7) {
      c = vec3(0.145, 0.16, 0.19);
      accent = shipLine(z - 0.79 * x + 0.18, 0.016) * smoothstep(0.67, 0.86, x);
      metal = 0.55;
      rough = 0.36;
    } else {
      c = vec3(0.30, 0.355, 0.40);
      pin = shipLine(x - 0.26, 0.018);
      accent = shipLine(x - 0.51, 0.048) * (1.0 - smoothstep(-0.40, 0.06, z));
      metal = 0.46;
      rough = 0.42;
    }
    if (profile) {
      float sill = smoothstep(0.72, 0.97, abs(vn.x)) * (1.0 - smoothstep(0.23, 0.26, across));
      c = mix(c, iron * 0.58, sill);
      c *= 1.0 - 0.23 * (1.0 - smoothstep(-0.01, 0.0, hatch));
    }
  } else {
    c = mix(c, paint, 0.22 * paintColor.w);
  }

  // No two plates left the mill, or were painted, quite alike
  c *= 1.0 + 0.26 * (tone - 0.5) + 0.12 * (cloud - 0.5);
  c = mix(c, c * vec3(1.035, 1.0, 0.955), smoothstep(0.55, 0.95, sheen) * 0.8);
  c = mix(c, c * vec3(0.955, 1.0, 1.045), smoothstep(0.45, 0.05, sheen) * 0.8);
  c = mix(c, c * vec3(0.60, 0.62, 0.66), second);
  c = mix(c, mix(c, vec3(0.50, 0.47, 0.42), 0.55) * 1.10, primer);
  c = mix(c, c * 0.66, service);
  if (armor) {
    c = mix(c, 0.58 * paint + vec3(0.055), accent * (0.82 - 0.57 * wear));
    c = mix(c, bronze, pin * (0.92 - 0.62 * wear));
    metal = mix(mix(metal, 0.10, accent * (1.0 - wear)), 0.75, pin);
    rough = mix(mix(rough, 0.36, accent * (1.0 - wear)), 0.40, pin);
  }

  // The coat's own grain, then what the years put on it and took off
  c *= (0.985 + brushed + 0.13 * (grit - 0.5) + 0.07 * (dust - 0.5)) * (1.0 - 0.30 * grime);
  c = mix(c, c * vec3(0.52, 0.47, 0.42), 0.62 * leak);
  c *= mix(vec3(1.0), vec3(0.60, 0.49, 0.40), heat * (0.63 + 0.36 * streak));
  float deposit = profile ? 1.0 - smoothstep(0.0, 0.048, min(joint, abs(hatch))) : 0.0;
  c *= 1.0 - 0.31 * deposit * (0.42 + streak);
  c = mix(c, bare * (0.85 + 0.30 * dust), chip);
  c *= 1.0 - 0.36 * slat;
  c *= 1.0 - 0.74 * max(cavity, recess);
  c *= 1.0 - 0.55 * butt;
  if (profile) c += (lip * 0.25 + rim * 0.20) * (0.45 + wear) * (1.0 - recess);

  rough += 0.17 * (sheen - 0.5) + 0.20 * grime + 0.16 * leak + 0.10 * (grit - 0.5)
      - 0.16 * specSample - 0.09 * wear + 0.14 * service + 0.10 * primer + 0.16 * heat;
  rough = mix(rough, 0.36, chip);
  metal = mix(metal, 0.90, chip);
  metal *= 1.0 - 0.45 * grime - 0.35 * leak;

  // Relief at two scales, with a second, turned sample that hides the
  // texture's repeat where a noise picks it.
  vec3 fineUV = uvw * 2.7 + seed;
  vec3 turnUV = uvw.zxy * 0.93 + 4.1;
  vec2 nx = texture(texNormal, fineUV.zy).xy * 2.0 - 1.0;
  vec2 ny = texture(texNormal, fineUV.xz).xy * 2.0 - 1.0;
  vec2 nz = texture(texNormal, fineUV.xy).xy * 2.0 - 1.0;
  vec2 mx = texture(texNormal, turnUV.zy).xy * 2.0 - 1.0;
  vec2 my = texture(texNormal, turnUV.xz).xy * 2.0 - 1.0;
  vec2 mz = texture(texNormal, turnUV.xy).xy * 2.0 - 1.0;
  float turn = 0.25 + 0.5 * cloud;
  nx = mix(nx, mx, turn);
  ny = mix(ny, my, turn);
  nz = mix(nz, mz, turn);
  vec3 detail = w.x * vec3(0.0, nx.yx) + w.y * vec3(ny.x, 0.0, ny.y) + w.z * vec3(nz, 0.0);
  // Each plate sits a hair off true, so a run of them breaks up a highlight
  vec3 cant = vec3(kind, sheen, tone) - 0.5;
  cant -= vn * dot(cant, vn);
  vec3 n = normalize(vn + detail * (fitting ? 0.26 : 0.40 * (1.0 - 0.6 * chip)) + fine * cant * 0.045
      + vec3(streak - 0.5, grit - 0.5, dust - 0.5) * 0.070);
  // Object-space surface gradient of the panel relief. Use the same
  // filtered masks as the color so narrow seams fade with distance.
  float depth = 0.0035 * recess + 0.006 * cavity + 0.0022 * butt + 0.0016 * slat - 0.0009 * chip
      - (profile ? 0.0016 * lip : 0.0);
  vec3 dx = dFdx(vertPos.xyz), dy = dFdy(vertPos.xyz);
  vec3 tx = cross(dy, vn), ty = cross(vn, dx);
  float area = dot(dx, tx);
  vec3 slope = (tx * dFdx(depth) + ty * dFdy(depth)) * sign(area) / max(abs(area), 1e-9);
  n = normalize(n + slope / (1.0 + 2.5 * length(slope)));
  // Nozzle finishes from Frame:drive. The outer surfaces range from
  // blued steel to machined edges (2..3). Inside the bell (4..5) the
  // liner picks up heat discoloration, then carbon toward the throat.
  if (fitting) {
    float polished = clamp(uv.y - 2.0, 0.0, 1.0);
    vec3 steel = mix(vec3(0.26, 0.25, 0.25), vec3(1.24, 1.29, 1.33), polished);
    if (uv.y >= 4.0) {
      float axial = uv.y - 4.0;
      float temper = smoothstep(0.03, 0.43, axial + (streak - 0.5) * 0.21);
      steel = mix(vec3(1.02, 0.69, 0.43), vec3(0.42, 0.55, 0.72), temper);
      steel *= 1.0 - smoothstep(0.32, 1.18, axial) * 0.79;
      polished = 0.68 - 0.57 * axial;
    }
    // Blasted and brushed, not mirrors: a whole petal facing the star
    // would otherwise turn into a white card.
    c = min(steel * (0.95 + brushed + 0.22 * streak - 0.35 * grime), vec3(0.62));
    rough = 0.70 - 0.22 * polished + 0.085 * grit + 0.12 * (streak - 0.5);
    metal = 0.95;
  }
  // Grooves hold no light, whatever lines them
  float hollow = max(max(cavity, recess), max(0.8 * butt, 0.6 * slat));
  metal *= 1.0 - 0.8 * hollow;
  setAlbedo(max(c * shipReflectance, vec3(0.0)));
  // Occlusion, read by the lighting passes (include/ship_brdf.glsl)
  setAlpha(uv.x * (1.0 - 0.45 * hollow));
  setDepth();
  setNormal(normalize((mWorldIT * vec4(n, 0.0)).xyz));
  setRoughness(clamp(rough + hollow * 0.25, 0.20, 0.90));
  setMaterial(Material_Ship + 0.1 * clamp(metal, 0.0, 1.0));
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

  vec3 axisSign = step(vec3(0.0), vn) * 2.0 - 1.0;
  vec2 uvX = uvw.zy;
  vec2 uvY = uvw.xz;
  vec2 uvZ = uvw.xy;
  if (shipReflectance <= 0.0) {
    uvX.x *= axisSign.x;
    uvY.x *= axisSign.y;
    uvZ.x *= axisSign.z;
  }

  vec3 diff =
      texture(texDiffuse, uvX).xyz * w.x
    + texture(texDiffuse, uvY).xyz * w.y
    + texture(texDiffuse, uvZ).xyz * w.z;
  if (dot(diffuseTint, diffuseTint) > 0.0) {
    diff *= diffuseTint;
  }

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
  // They darken the albedo and, below, dip the normal across each groove,
  // filtered with fwidth and faded before the Nyquist limit to prevent moire.
  vec3 panelCell = vertPos.xyz * vec3(2.2, 2.2, 1.4);
  vec3 gridD = abs(fract(panelCell) - 0.5);      // 0.5 at a groove
  vec3 panelFw = max(fwidth(panelCell), vec3(1e-4));
  vec3 grooveHalfW = vec3(0.025);
  vec3 grooveAA = max(vec3(0.015), panelFw * 0.75);
  vec3 groove = 1.0 - smoothstep(max(grooveHalfW - grooveAA, vec3(0.0)), grooveHalfW + grooveAA, 0.5 - gridD);
  vec3 nyquistFade = (1.0 - smoothstep(0.12, 0.45, panelFw)) * min(vec3(1.0), (grooveHalfW * 2.0) / panelFw);
  groove *= nyquistFade;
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

    // Whiteout triplanar normal blending in object space with axis sign flips
    // on negative faces so tangent offsets orient consistently on -X, -Y, -Z walls.
    vec3 nX = vec3(vn.x * max(tX.z, 0.05), vn.y + tX.y, vn.z + tX.x * axisSign.x);
    vec3 nY = vec3(vn.x + tY.x * axisSign.y, vn.y * max(tY.z, 0.05), vn.z + tY.y);
    vec3 nZ = vec3(vn.x + tZ.x * axisSign.z, vn.y + tZ.y, vn.z * max(tZ.z, 0.05));
    vec3 objN = normalize(nX * w.x + nY * w.y + nZ * w.z);
    // Each groove's walls face across it
    vec3 grooveSide = sign(fract(panelCell) - 0.5) * groove * 0.35;
    objN = normalize(objN - grooveSide * (1.0 - abs(vn)));
    N = normalize((mWorldIT * vec4(objN, 0.0)).xyz);
  }
#endif

  float metal = clamp(0.35 + 0.55 * specSample + 0.30 * scuff, 0.15, 0.92);
  metal *= (1.0 - 0.45 * grime - 0.20 * streaks);
  metal *= (1.0 - 0.75 * panel);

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

    // Painted coats and livery stripes behave as dielectric enamel over bare alloy.
    metal *= 1.0 - 0.18 * weight * (1.0 - 0.35 * grime);
    metal = mix(metal, 0.12, alpha * 0.86);
  }
#endif

  // Calibrated linear albedo for ship_brdf.glsl (dark raw metal textures
  // average ~0.05-0.15 linear; scale into physical alloy reflectance ~0.12-0.55).
  vec3 c = clamp(diff * 3.8, vec3(0.0), vec3(0.85));
  float ao = uv.x * (1.0 - 0.45 * panel);

  // Optical-camo & dimensional phase stealth (CloakVisuals via drawUser[1]):
  //   x = phase (0..1), y = time, z = mode (0 = active cloak, 1 = arrival cover)
  float cloakPhase = drawUser[1].x;
  float materialId = Material_Ship + 0.1 * clamp(metal, 0.0, 1.0);
  if (cloakPhase > 0.001) {
    float cloakTime = drawUser[1].y;
    float cloakMode = clamp(drawUser[1].z, 0.0, 1.0);
    // Sweeping longitudinal dissolve wave from nose to tail during engage/disengage
    float waveFront = mix(-1.35, 1.35, cloakPhase);
    float hullZ = vertPos.z;
    float cloakedZone = smoothstep(waveFront + 0.22, waveFront - 0.22, hullZ) * smoothstep(0.0, 0.15, cloakPhase);
    float frontBand = exp(-pow((hullZ - waveFront) / 0.11, 2.0)) * sin(clamp(cloakPhase, 0.0, 1.0) * 3.14159);

    vec3 viewDir = normalize(-pos);
    float ndv = abs(dot(N, viewDir));
    float fresnel = pow(1.0 - ndv, 2.3);

    // Moving phase scanlines & micro-shimmer lattice across the cloaked hull
    float scan = 0.5 + 0.5 * sin(vertPos.z * 26.0 - cloakTime * 5.5 + vertPos.y * 8.0);
    float shimmer = 0.5 + 0.5 * sin(vertPos.x * 19.0 + vertPos.y * 17.0 + cloakTime * 4.2);

    // Screen-space interleaved gradient noise for optical-camo ghost transparency:
    // center of the hull ghosts into space behind it while grazing edges stay crisp.
    float ign = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
    float keepProb = mix(1.0, clamp(0.20 + 0.72 * fresnel + 0.14 * scan * shimmer + frontBand * 0.9, 0.18, 1.0), cloakedZone);
    if (ign > keepProb) discard;

    // Distinct colourblind-safe stealth palettes:
    //   Active cloak: electric cyan-teal; Post-jump arrival cover: warm silver-gold
    vec3 stealthTint = mix(vec3(0.14, 0.92, 0.88), vec3(0.95, 0.86, 0.54), cloakMode);
    vec3 darkStealth = c * mix(1.0, 0.18, cloakedZone);
    float rimGlow = (fresnel * (0.65 + 0.35 * scan) * cloakedZone) + frontBand * 1.15;
    c = mix(darkStealth, stealthTint * (0.45 + 0.95 * rimGlow), clamp(rimGlow * 0.85 + 0.18 * cloakedZone, 0.0, 1.0));
    if (rimGlow > 0.38) {
      materialId = Material_NoShade;
    }
  }

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(c);
  setAlpha(ao);
  setDepth();
  setNormal(N);
  setRoughness(clamp(rough, 0.20, 0.96));
  setMaterial(materialId);
}
