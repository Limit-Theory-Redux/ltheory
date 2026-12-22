#ifndef include_cloak
#define include_cloak

/* -- Cloak dissolve & Fresnel shimmer (fragment) ------------------------------
   Optical-camo & dimensional phase stealth driven by CloakVisuals via
   drawUser[1]:
     x = phase (0..1), y = time, z = mode (0 = active cloak, 1 = arrival cover)

   Usage: #include fragment, #include deferred, #include draw_block, #include cloak.
   Call applyCloak(albedo, worldNormal, materialId) before writing G-buffer
   outputs. Fast-returns when cloakPhase <= 0.001 so uncloaked meshes pay no
   extra shader cost.
----------------------------------------------------------------------------- */

void applyCloak(inout vec3 c, vec3 worldNormal, inout float materialId) {
  float cloakPhase = drawUser[1].x;
  if (cloakPhase <= 0.001) return;

  float cloakTime = drawUser[1].y;
  float cloakMode = clamp(drawUser[1].z, 0.0, 1.0);
  // Sweeping longitudinal dissolve wave from nose to tail during engage/disengage
  float waveFront = mix(-1.35, 1.35, cloakPhase);
  float hullZ = vertPos.z;
  float cloakedZone = smoothstep(waveFront + 0.22, waveFront - 0.22, hullZ) * smoothstep(0.0, 0.15, cloakPhase);
  float frontBand = exp(-pow((hullZ - waveFront) / 0.11, 2.0)) * sin(clamp(cloakPhase, 0.0, 1.0) * 3.14159);

  float nLen = length(worldNormal);
  vec3 N = nLen > 1e-5 ? (worldNormal / nLen) : vec3(0.0, 1.0, 0.0);
  float pLen = length(pos);
  vec3 viewDir = pLen > 1e-5 ? (-pos / pLen) : vec3(0.0, 0.0, 1.0);
  float ndv = abs(dot(N, viewDir));
  float fresnel = pow(clamp(1.0 - ndv, 0.0, 1.0), 2.3);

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

#endif
