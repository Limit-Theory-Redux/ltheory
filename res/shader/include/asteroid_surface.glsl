#ifndef include_asteroid_surface
#define include_asteroid_surface

/* -- Procedural asteroid surface -------------------------------------------------
   The colour, roughness and material of a procedural asteroid at an object-space
   point (AsteroidProcMesh.lua writes the three parameter vectors per variant):
     surfA  x composition (0 C, 1 S, 2 M, 3 D), y seed, z regolith amount, w veins
     surfB  rgb rock tint, w albedo
     surfC  rgb regolith tint, w ice amount
   `detail` is the rock texture's luminance at the fragment (asDetail), `ao` the
   mesh's baked occlusion (1 open, 0 deep).
   Regolith gathers in hollows and smooths the texture; fresh rock shows on
   convex edges; veins are thin ridged-noise seams of metal; ice lies in patches
   and in shadowed hollows.
----------------------------------------------------------------------------- */

/* Blended triplanar weights for an object-space normal: the three projections
   fade into each other (sharpened so each face still reads one projection), so
   the texture never breaks along the mesh's triangles. Call sites sample:
     vec3 w = asTriWeights(vertNormal);
     texture(t, p.yz) * w.x + texture(t, p.zx) * w.y + texture(t, p.xy) * w.z */
vec3 asTriWeights(vec3 n) {
  vec3 w = pow(abs(normalize(n)), vec3(4.0));
  return w / max(w.x + w.y + w.z, 1e-5);
}

/* The rock texture's detail at point `p` (object space, in the units the texture
   repeats in), around 1: its luminance over its own average (the last mip). Two
   frequencies `lo` and `hi` mixed by `t` (frequency-domain mixing, fdm), blended
   triplanar while `near` > 0; once a pixel covers more of the rock than its fine
   detail is wide (`near` 0), one projection (the normal's dominant axis) at the
   low frequency. `n` is the object-space normal. Reads `texDiffuse`: the shader
   declares it before including this file. Call in uniform control flow (it takes
   the gradients for the sampling in its branches). */
float asDetail(vec3 p, vec3 n, float near, float lo, float hi, float t) {
  vec3 gx = dFdx(p);
  vec3 gy = dFdy(p);
  vec3 pLo = lo * p;
  vec3 lx = gx * lo, ly = gy * lo;
  vec4 c;
  if (near > 0.0) {
    vec3 tw = asTriWeights(n);
    vec3 pHi = hi * p;
    vec3 hx = gx * hi, hy = gy * hi;
    vec4 texLo = textureGrad(texDiffuse, pLo.yz, lx.yz, ly.yz) * tw.x
               + textureGrad(texDiffuse, pLo.zx, lx.zx, ly.zx) * tw.y
               + textureGrad(texDiffuse, pLo.xy, lx.xy, ly.xy) * tw.z;
    vec4 texHi = textureGrad(texDiffuse, pHi.yz, hx.yz, hy.yz) * tw.x
               + textureGrad(texDiffuse, pHi.zx, hx.zx, hy.zx) * tw.y
               + textureGrad(texDiffuse, pHi.xy, hx.xy, hy.xy) * tw.z;
    c = mix(texLo, texHi, t);
  } else {
    vec3 an = abs(n);
    if (an.x >= an.y && an.x >= an.z) c = textureGrad(texDiffuse, pLo.yz, lx.yz, ly.yz);
    else if (an.y >= an.z) c = textureGrad(texDiffuse, pLo.zx, lx.zx, ly.zx);
    else c = textureGrad(texDiffuse, pLo.xy, lx.xy, ly.xy);
  }
  float texAvg = lum(linear(textureLod(texDiffuse, vec2(0.5), 16.0).xyz));
  return clamp(lum(linear(c.xyz)) / max(texAvg, 1e-3), 0.0, 2.5);
}

float asHash(vec3 p3) {
  p3 = fract(p3 * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yxz + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

float asNoise(vec3 p) {
  vec3 i = floor(p);
  vec3 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(asHash(i + vec3(0, 0, 0)), asHash(i + vec3(1, 0, 0)), f.x),
                 mix(asHash(i + vec3(0, 1, 0)), asHash(i + vec3(1, 1, 0)), f.x), f.y),
             mix(mix(asHash(i + vec3(0, 0, 1)), asHash(i + vec3(1, 0, 1)), f.x),
                 mix(asHash(i + vec3(0, 1, 1)), asHash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float asFbm(vec3 p, int octaves) {
  float a = 0.0, w = 0.5, tw = 0.0;
  for (int i = 0; i < 6; i++) {
    if (i >= octaves) break;
    a += w * asNoise(p);
    tw += w;
    w *= 0.5;
    p = p * 2.07 + vec3(13.1, 7.3, 3.9);
  }
  return a / tw;
}

/* Relief finer than the mesh, in object units (the rock's radius is 1): ridged
   crests, grit and pits. Shading only (asBump), so it costs no vertices. */
float asRelief(vec3 p) {
  float ridge = 1.0 - abs(2.0 * asNoise(p * 9.0) - 1.0);
  float grit = asFbm(p * 28.0, 3);
  float pits = smoothstep(0.75, 0.9, asNoise(p * 55.0));
  return 0.008 * ridge * ridge + 0.004 * grit - 0.002 * pits;
}

/* N tilted by the slope of the height h (world units) across the pixel
   (screen-space derivatives: bump mapping without tangents). */
vec3 asBump(vec3 N, vec3 worldPos, float h) {
  vec3 dpdx = dFdx(worldPos);
  vec3 dpdy = dFdy(worldPos);
  float dhdx = dFdx(h);
  float dhdy = dFdy(h);
  vec3 r1 = cross(dpdy, N);
  vec3 r2 = cross(N, dpdx);
  float det = dot(dpdx, r1);
  if (abs(det) < 1e-12) return N;
  vec3 grad = sign(det) * (dhdx * r1 + dhdy * r2);
  return normalize(abs(det) * N - grad);
}

void asteroidSurface(vec3 p, float detail, float ao, vec4 surfA, vec4 surfB, vec4 surfC,
                     out vec3 albedo, out float roughness, out float material) {
  vec3 sp = p + vec3(surfA.y, surfA.y * 1.7, surfA.y * 0.6);
  float comp = surfA.x;

  // Rock: the tint, mottled at large scale, carrying the texture's detail
  float mottle = asFbm(sp * 1.6, 3);
  float bands = asNoise(vec3(sp.x * 0.6, sp.y * 4.5, sp.z * 0.6)); // faint strata
  vec3 rock = surfB.rgb * surfB.w * (0.75 + 0.5 * mottle) * (0.9 + 0.2 * bands);
  vec3 c = rock * detail;

  // Regolith: dust in hollows and on gentle ground; fresh rock on convex edges
  float hollow = saturate((0.85 - ao) * 2.5);
  float n = asFbm(sp * 5.0, 3);
  float reg = surfA.z * smoothstep(0.25, 0.75, 0.55 * hollow + 0.6 * n + 0.15 * surfA.z);
  vec3 dust = surfC.rgb * surfB.w * (0.85 + 0.3 * mottle) * mix(detail, 1.0, 0.6);
  c = mix(c, dust, reg);
  roughness = 1.0;
  material = Material_Diffuse;

  // Metal veins: seams where ridged noise crests (wider and more of them on M-types)
  if (surfA.w > 0.0) {
    // Thin seams: where two noise fields cross their middles (a network, not blotches)
    float v = abs(asNoise(sp * 2.6 + 11.0) - 0.5) + 0.35 * abs(asNoise(sp * 7.0 + 3.0) - 0.5);
    float width = mix(0.006, 0.025, surfA.w);
    float vein = (1.0 - smoothstep(width * 0.5, width, v)) * (1.0 - 0.7 * reg);
    // Flecks of metal in M-type rock between the seams
    if (comp > 1.5 && comp < 2.5) {
      vein = max(vein, step(0.82, asNoise(sp * 38.0)) * 0.8 * (1.0 - reg));
    }
    vec3 metal = vec3(0.40, 0.38, 0.35) * (0.8 + 0.3 * detail);
    c = mix(c, metal, vein);
    if (vein > 0.5) {
      material = Material_Metal;
      roughness = 0.35;
    }
  }

  // Ice: patches, thicker in the hollows
  if (surfC.w > 0.0) {
    float patchN = asFbm(sp * 2.4 + 50.0, 4);
    // Frost in the hollows first, patches on open ground only on the icier rocks
    float ice = smoothstep(0.74 - 0.08 * surfC.w, 0.8 - 0.08 * surfC.w, patchN + 0.25 * hollow);
    vec3 iceC = vec3(0.42, 0.46, 0.50) * (0.85 + 0.15 * detail);
    ice *= 0.7;
    c = mix(c, iceC, ice);
    roughness = mix(roughness, 0.5, ice);
  }

  albedo = c;
}

/* -- Ore -----------------------------------------------------------------------
   Ore veins as they show in real rock: fractures filled with the ore mineral
   (hematite, chalcopyrite, bauxite, beryl...) with pale gangue (quartz, calcite)
   through it, the more gangue the poorer the rock; metallic ores with a sheen;
   and an oxidation stain spreading round the vein (rust round iron, malachite
   round copper). `vein` is the rock's vein
   volume (AsteroidProcMesh.bakeVeins) at the point: x the signed distance across
   the nearest vein in its half-thicknesses (the vein where |x| < 1), y the
   distance to it in rock units, z how sharply the surface cuts it (0 where the
   sheet lies along the surface: there it would smear into maze-like bands).
     oreA  rgb the ore mineral's colour, w richness (0 none)
     oreB  x metallic (its specks glint), y the stain's strength
     oreC  rgb the stain's colour
     oreD  rgb the vein's fill (gangue) */
// A vein's edge wobbles a little; less where the surface cuts it at a slant (z), or
// the wobble would meander across the wide band its edge spans there
/* How strongly the veins show here (0..1): broad patches where they swell full and
   others where they pinch out into the rock, so no vein runs evenly end to end. */
float asVeinStrength(vec3 sp) {
  float s = asFbm(sp * 2.4 + 71.0, 3) + 0.35 * (asNoise(sp * 7.1 + 37.0) - 0.5);
  return smoothstep(0.26, 0.66, s);
}

float asVeinDist(vec3 sp, vec3 vein, float near) {
  // Thinner where the vein is weak, a little ragged everywhere
  float pinch = (0.75 + 0.5 * asNoise(sp * 5.3 + 9.0)) * mix(0.3, 1.0, asVeinStrength(sp));
  return abs(vein.x) / pinch + 0.12 * (asFbm(sp * 17.0, 2) - 0.5) * near * vein.z;
}

/* How far a vein stands proud of the rock (object units): the fill weathers out
   harder than the rock round it. */
float asVeinRelief(vec3 sp, vec3 vein, vec4 oreA, float near) {
  if (oreA.w <= 0.0) return 0.0;
  return (1.0 - smoothstep(0.6, 1.4, asVeinDist(sp, vein, near))) * vein.z * asVeinStrength(sp) * 0.0025;
}

/* Where to read the vein volume: the point nudged by noise, so veins meander at
   a scale finer than their baked paths (object units, the rock's radius ~1). */
vec3 asVeinWarp(vec3 p) {
  vec3 w1 = vec3(asNoise(p * 3.1 + 5.0), asNoise(p * 3.1 + 17.0), asNoise(p * 3.1 + 29.0)) - 0.5;
  vec3 w2 = vec3(asNoise(p * 9.7 + 41.0), asNoise(p * 9.7 + 53.0), asNoise(p * 9.7 + 67.0)) - 0.5;
  return p + 0.03 * w1 + 0.008 * w2;
}

/* How sharply the surface cuts a vein: how fast its across-distance changes
   along the surface (thicknesses per object unit). Call in uniform control flow. */
float asVeinCut(float across, vec3 objPos) {
  float g = fwidth(across) / max(length(fwidth(objPos)), 1e-6);
  return smoothstep(25.0, 80.0, g);
}

void asOre(vec3 sp, vec3 vein, vec4 oreA, vec4 oreB, vec4 oreC, vec4 oreD, float detail, float near,
           inout vec3 c, inout float rough, inout float material) {
  if (oreA.w <= 0.0) return;
  float rich = oreA.w;
  // The stain: broad and mottled, fading out from the vein over a good stretch of rock
  float strength = asVeinStrength(sp);
  float reach = 0.04 + 0.1 * rich;
  float stain = (1.0 - smoothstep(0.0, reach, vein.y)) * (0.35 + 0.65 * asFbm(sp * 6.5, 3)) * oreB.y
              * mix(0.25, 1.0, strength);
  c = mix(c, oreC.rgb * mix(1.0, detail, 0.7), min(1.0, stain));
  // The vein: the ore mineral, pale gangue through it in streaks and blebs (more of
  // it in poorer rock), both carrying the rock's texture
  // Richer rock, fuller veins
  float width = 0.8 + 0.8 * rich;
  // A soft edge: the fill thins into the rock rather than stopping at a line
  float body = 1.0 - smoothstep(0.35 * width, 1.35 * width, asVeinDist(sp, vein, near));
  body *= body * (3.0 - 2.0 * body) * vein.z * strength;
  if (body <= 0.0) return;
  vec3 gangue = oreD.rgb * mix(1.0, detail, 0.6);
  vec3 ore = oreA.rgb * mix(1.0, detail, 0.6);
  float blebs = asFbm(sp * 40.0, 2) + 0.15 * (asNoise(sp * 110.0) - 0.5) * near;
  float oreShare = smoothstep(0.75 - 0.55 * rich, 0.95 - 0.55 * rich, blebs + 0.25);
  c = mix(c, mix(gangue, ore, oreShare), 0.85 * body);
  rough = mix(rough, 0.7, body);
  // Metal ores shine where the ore is (rough enough not to mirror the sky)
  if (oreB.x > 0.5 && body * oreShare > 0.5) { material = Material_Metal; rough = 0.5; }
}

#endif