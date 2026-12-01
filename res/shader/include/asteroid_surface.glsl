#ifndef include_asteroid_surface
#define include_asteroid_surface

/* -- Procedural asteroid surface -------------------------------------------------
   The colour, roughness and material of a procedural asteroid at an object-space
   point (AsteroidProcMesh.lua writes the three parameter vectors per variant):
     surfA  x composition (0 C, 1 S, 2 M, 3 D), y seed, z regolith amount, w veins
     surfB  rgb rock tint, w albedo
     surfC  rgb regolith tint, w ice amount
   `detail` is the rock texture's luminance at the fragment (sampled by the caller
   with frequency-domain mixing), `ao` the mesh's baked occlusion (1 open, 0 deep).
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
   Ore in the rock's veins (AsteroidProcMesh.veins: branching lightning across
   the rock as sheets, baked into a volume): `vein` is that volume at the point,
   x the signed distance across the nearest vein in its own half-thicknesses (the
   vein where |x| < 1), y its order (0 a trunk, 1 the finest branch). Trunks
   always carry ore, finer branches the richer the rock. Three soft layers blend
   it into the host rock: the vein (its edge wandering a little), an alteration
   halo fading away from it, and grains of ore scattered close by. The ore's
   colour never fully replaces the rock, whose texture shows through it.
     oreA  rgb the ore's colour, w richness (0 none)
     oreB  x metallic, y extra brightness, w crystals */
float asVeinCarry(float order, float rich) {
  return 1.0 - smoothstep(rich * 1.1 - 0.2, rich * 1.1 + 0.05, order);
}

/* Thicknesses from a vein's middle, pinching and swelling along it a little more
   than the baked walk does, its edge wandering. */
float asVeinDist(vec3 sp, vec2 vein, float near) {
  float pinch = 0.65 + 0.7 * asNoise(sp * 4.3 + 9.0);
  return abs(vein.x) / pinch + 0.6 * (asFbm(sp * 11.0, 2) - 0.5) * (0.4 + 0.6 * near);
}

/* How far a vein stands proud of the rock (object units; negative: recessed):
   metal ores weather out harder than the rock round them, the others sink in. */
float asVeinRelief(vec3 sp, vec2 vein, vec4 oreA, vec4 oreB, float near) {
  if (oreA.w <= 0.0) return 0.0;
  float carry = asVeinCarry(vein.y, oreA.w);
  float body = 1.0 - smoothstep(0.6, 1.6, asVeinDist(sp, vein, near));
  return body * carry * (oreB.x > 0.5 ? 0.006 : -0.004);
}

void asOre(vec3 sp, vec2 vein, vec4 oreA, vec4 oreB, float detail, float near,
           inout vec3 c, inout float rough, inout float material) {
  if (oreA.w <= 0.0) return;
  float rich = oreA.w;
  float carry = asVeinCarry(vein.y, rich);
  if (carry <= 0.0) return;
  float d = asVeinDist(sp, vein, near);
  float body = (1.0 - smoothstep(0.7, 1.3, d)) * carry;
  float halo = (1.0 - smoothstep(1.0, 5.0 + 5.0 * rich, d)) * carry;
  // Grains: scattered by the veins, denser in richer rock
  float grain = 0.0;
  if (near > 0.0) {
    float p = mix(0.97, 0.84 - 0.06 * rich, halo);
    grain = smoothstep(p, p + 0.03, asNoise(sp * 64.0)) * halo * near;
  }
  vec3 tex = vec3(mix(1.0, detail, 0.6));
  // Muted: halfway to its own grey, and taking on some of the rock's colour
  vec3 muted = mix(oreA.rgb, vec3(lum(oreA.rgb)), 0.35);
  vec3 oreCol = mix(muted * tex * (1.0 + 0.2 * oreB.y), c * 1.6, 0.18);
  if (oreB.w > 0.5) oreCol *= 1.0 + 0.35 * grain;
  // Alteration: the rock round the vein takes on a dull trace of the ore
  c = mix(c, mix(c, muted * 0.45 * tex, 0.5), 0.3 * halo);
  float m = clamp(0.7 * body + 0.45 * grain, 0.0, 0.7);
  c = mix(c, oreCol, m);
  if (m > 0.35) rough = oreB.x > 0.5 ? 0.6 : 0.75;
}

#endif