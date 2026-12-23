#ifndef include_nebula
#define include_nebula

/* -- Blobs of gas and dust, at a point --------------------------------------------------
   Soft ellipsoids of gas or of dust (RenderCoreSystem:setNebulaBlobs) and the light
   they send toward the eye, for the passes that hold them: light/fog_fill (per
   froxel) and light/fog_detail (per pixel, for the detail the froxels can't hold).

   The gas glows by itself where the star's light ionizes it: dim where shielded,
   steeply brighter along the rims facing the star (a short probe toward the
   star through the gas's own forms lights the near side of each filament), and
   with its density squared, in a deep and a hot colour per cloud. It gathers
   into ridged filaments and sheets, ragged at the cloud's edge; soft dust lanes
   run through it, scattering a little of the star's light. A blob of dust
   (blobColor.w 1) glows nowhere: it sends on its grains' share of the star's light
   (a quarter of it against a white surface facing the star, as include/dust_cloud).

   The includer declares, before including it: the blob arrays (blobPos,
   blobRadii, blobColor, blobGlow, blobCount), blobScatter, blobAmbient,
   blobSelfShadow, blobWisp, nebulaOrigin, nebulaDetail, nebulaLook, lightDir,
   lightColor, the occluders (occluders, occluderCount) and the fogNoise sampler.

     noiseAt(x, footprint)      the noise volume at x (in its cells), at a
                                footprint's mip
     bodyShadow(p)              the star's light at p past the planets and moons
     nebulaMedia(p, V, footprint, vis, light, sigma)
                                the nebulae at p seen along V: light sent toward
                                the eye and extinction, both per world unit
     nebulaBlobs, nebulaGas, nebulaShade
                                its steps, for a caller that shades one point
                                twice (light/fog_detail)
     nebulaEnvelope(p)          how much cloud the blobs hold at p, without the
                                noise (where a march's steps go)
----------------------------------------------------------------------------- */

// The noise volume at x (in its cells: it repeats every 8), for a froxel
// `footprint` cells across (its mip: finer noise gives its mean).
vec4 noiseAt(vec3 x, float footprint) {
  return textureLod(fogNoise, x * 0.125, log2(max(footprint * 16.0, 1.0)));
}

// --- The star's light at a point -------------------------------------------------------
// Past the planets and moons (soft-edged, the penumbra widening with distance).
float bodyShadow(vec3 p) {
  float vis = 1.0;
  for (int i = 0; i < 8; i++) {
    if (i >= occluderCount) break;
    vec3 oc = occluders[i].xyz - p;
    float R = occluders[i].w;
    float t = dot(oc, lightDir);
    if (t <= 0.0) continue;
    float d = length(oc - lightDir * t);
    float pen = R * 0.02 + t * 0.012;
    vis *= smoothstep(R - pen, R + pen, d);
  }
  return vis;
}

// --- Local nebula and dust clouds ------------------------------------------------------
// Soft ellipsoids: (1 - r^2)^2 inside, r the distance in the blob's radii.
float blobProfile(int i, vec3 p) {
  vec3 q = (p - blobPos[i].xyz) / blobRadii[i].xyz;
  float r2 = dot(q, q);
  return r2 < 1.0 ? (1.0 - r2) * (1.0 - r2) : 0.0;
}

// What the carving blobs leave of the density at p.
float blobCarve(vec3 p) {
  float keep = 1.0;
  for (int j = 0; j < 16; j++) {
    if (j >= blobCount) break;
    if (blobPos[j].w < 0.0) keep *= 1.0 - min(1.0, -blobPos[j].w) * blobProfile(j, p);
  }
  return keep;
}

// How far from o toward d stays inside blob i (0 if o is outside it).
float blobExit(int i, vec3 o, vec3 d) {
  vec3 r = blobRadii[i].xyz;
  vec3 oo = (o - blobPos[i].xyz) / r;
  vec3 dd = d / r;
  float a = dot(dd, dd), b = dot(oo, dd), c = dot(oo, oo) - 1.0;
  float disc = b * b - a * c;
  if (disc <= 0.0) return 0.0;
  return max((-b + sqrt(disc)) / a, 0.0);
}

// Ridges at x, sharp at any scale: a sum of sines along rotated axes (no texture, no hash),
// folded so its zero crossings become creases, 1 on a crease, about 0.3 on average.
float ridgedSines(vec3 x) {
  // Twisted before it is folded, so the ridges curl rather than run straight
  x += 0.55 * sin(x.yzx * 0.73 + 1.7);
  float n = dot(sin(x), cos(x.zxy * 1.13)) * 0.3333;
  float r = 1.0 - abs(n);
  return r * r * r;
}

// The finest filaments' cell, in fine cells: the first analytic octave's (the second is
// RIDGE_STEP times finer)
const float RIDGE_CELL = 0.25;
const float RIDGE_STEP = 0.43;

// The nebulae's gas at p, for `env` of cloud there (the blobs' profiles): its
// large forms and the filaments warped by them. Returns x the gas (thickest
// along the ridged noise's creases, eroded at the cloud's ragged edge), y the
// dust (lanes where the second large field runs high, soft-edged, frayed by
// the fine one), z a patchiness for the colour (0..1).
vec3 nebulaGas(vec3 p, float env, float footprint) {
  vec4 big = noiseAt(nebulaOrigin.xyz + p / nebulaOrigin.w, footprint / nebulaOrigin.w);
  vec3 warp = vec3(big.a - 0.5, big.r - 0.5, big.a - big.r) * 1.5;
  vec4 fine = noiseAt(nebulaDetail.xyz + p / nebulaDetail.w + warp, footprint / nebulaDetail.w);
  float creases = mix(big.g, fine.g, 0.65);
  // The finest filaments fray the creases, from analytic ridges in two octaves below the
  // texture's (a texel there would come out blobby): only where a pixel is smaller than
  // their cells, each fading out as its cell nears the pixel's size, so nothing aliases
  // (the froxels and the probes see none of them). Their space is the fine cells', warped
  // as the fine noise is and further by the fine noise itself.
  float cell = nebulaDetail.w * RIDGE_CELL;
  float m = footprint / cell;
  if (m < 1.0) {
    vec3 x = (nebulaDetail.xyz + p / nebulaDetail.w) / RIDGE_CELL + warp * 2.0
        + (fine.rga - 0.5) * 1.6;
    float r1 = ridgedSines(x);
    creases += (1.0 - smoothstep(0.3, 1.0, m)) * 0.34 * (r1 - 0.3);
    float m2 = m / RIDGE_STEP;
    if (m2 < 1.0) {
      // The next octave, turned against the first so their ridges cross
      vec3 y = mat3(0.00, 0.80, 0.60, -0.80, 0.36, -0.48, -0.60, -0.48, 0.64) * x / RIDGE_STEP;
      creases += (1.0 - smoothstep(0.3, 1.0, m2)) * 0.2 * (ridgedSines(y) - 0.3) * r1 * 2.0;
    }
  }
  float ridge = smoothstep(0.35, 0.85, creases);
  // Ragged where the cloud thins out: the large forms eat into its edge
  float body = smoothstep(0.15, 0.75, env * (0.6 + 0.9 * big.r));
  float gas = env * body * mix(1.0, 3.2 * ridge * ridge * ridge, blobWisp);
  float dust = env * nebulaLook.w * smoothstep(0.53, 0.73, big.a + 0.35 * (fine.r - 0.5));
  return vec3(gas, dust, clamp(0.5 + 0.9 * (fine.a - 0.5) + 0.6 * (big.r - 0.5), 0.0, 1.0));
}

// How much cloud the blobs hold at camera-relative p (their profiles, cut by the carving
// blobs), without the noise: cheap, for placing a march's steps where the gas can be.
float nebulaEnvelope(vec3 p) {
  float env = 0.0;
  for (int i = 0; i < 16; i++) {
    if (i >= blobCount) break;
    float w = blobPos[i].w;
    if (w > 0.0) env += w * blobProfile(i, p);
  }
  return env > 0.0 ? env * blobCarve(p) : 0.0;
}

// The blobs at camera-relative p: `env` how much cloud (their profiles, cut by the
// carving blobs), `tSun` how much of the star's light reaches this deep into them,
// and their colours (`deep`'s w how much of it is dust). False outside them all.
bool nebulaBlobs(vec3 p, out float env, out float tSun, out vec4 deep, out vec3 hot) {
  env = 0.0;
  tSun = 1.0;
  deep = vec4(0.0);
  hot = vec3(0.0);
  float tau = 0.0;
  for (int i = 0; i < 16; i++) {
    if (i >= blobCount) break;
    float w = blobPos[i].w;
    if (w <= 0.0) continue;
    float e = w * blobProfile(i, p);
    if (e <= 1e-4) continue;
    env += e;
    deep += e * blobColor[i];
    hot += e * blobGlow[i].rgb;
    // each blob's dust toward the star (its mean profile is a half)
    tau += w * 0.5 * blobExit(i, p, lightDir);
  }
  if (env <= 0.0) return false;
  deep /= env;
  hot /= env;
  env *= blobCarve(p);
  // Light scattered many times inside reaches deeper than the direct beam:
  // a third of it falls off four times slower.
  tau *= blobSelfShadow * spaceFogDensity;
  tSun = mix(exp(-tau), exp(-0.25 * tau), 0.35);
  return true;
}

// The light the nebula at p sends along V and its extinction, both per world
// unit: for `here` its gas, dust and patchiness (nebulaGas), `probe` its gas a
// little toward the star, `tSun` and `vis` the star's light reaching p.
// The light the last nebulaShade sent out as if alike in every direction: its dust's scattering
// without its forward lobe (the lobe's mean is 1). The surfaces round a cloud take this, not what
// one view of it sees (light/fog_fill, light/global `cloudLight`).
vec3 nebulaIsoLight = vec3(0.0);

void nebulaShade(vec3 V, vec3 here, float probe, float tSun, float vis, vec4 deep, vec3 hot,
                 out vec3 light, out float sigma) {
  float gas = here.x, dust = here.y;
  // The gas's own forms shade it too: the near side of a filament is lit, its lee is not.
  float lit = tSun * vis * exp(-1.6 * blobSelfShadow * max(probe - 0.35 * gas, 0.0));

  // The gas glows by itself where the star's light ionizes it: mostly dim,
  // bright and hot along the rims facing the star, the bright parts where it
  // is densest (it glows with its density squared, per unit of it).
  float ion = 0.25 + 1.4 * lit * lit;
  float heat = clamp(smoothstep(0.15, 0.7, lit) * (0.3 + 1.2 * here.z), 0.0, 1.0);
  vec3 hue = mix(deep.rgb, hot, heat);
  hue = mix(vec3(dot(hue, vec3(0.2126, 0.7152, 0.0722))), hue, 0.75);
  vec3 glow = hue * (nebulaLook.x * ion * min(gas, 2.5) * (1.0 - deep.w));
  // The dust scatters a little of the star's light, forward, and the nebula's
  float c = dot(V, lightDir);
  const float g = 0.4;
  float phase = 0.7 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5) + 0.3;
  vec3 sunLight = lightColor * nebulaLightTint(lightDir, spaceLightTint);
  vec3 dustTint = mix(vec3(dot(deep.rgb, vec3(0.3333))), deep.rgb, 0.3) * 0.6;
  vec3 laneLight = (sunLight * (blobScatter * phase * lit) + spaceFogColor(V) * blobAmbient) * dustTint;

  // A blob of dust: its grains' share of the star's light, spread over the sphere
  vec3 grains = deep.w * deep.rgb;
  vec3 sky = spaceFogColor(V);
  vec3 even = grains * (0.25 * lit * sunLight + sky);
  glow += grains * (0.25 * lit * min((1.0 - 0.36) / pow(1.36 - 1.2 * c, 1.5), 6.0) * sunLight + sky);

  light = spaceFogDensity * (gas * glow + dust * laneLight);
  vec3 dustIso = (sunLight * (blobScatter * lit) + spaceFogColor(V) * blobAmbient) * dustTint;
  nebulaIsoLight = spaceFogDensity * (gas * mix(glow, even, deep.w) + dust * dustIso);
  sigma = spaceFogDensity * (gas * mix(nebulaLook.y, 1.0, deep.w) + dust * nebulaLook.z);
}

// The nebulae at camera-relative p, seen along V: `light` they send toward the
// eye and their extinction `sigma`, both per world unit (0 outside them), for a
// froxel `footprint` across; `vis` is how much of the star's light reaches p past
// the planets and the ships.
void nebulaMedia(vec3 p, vec3 V, float footprint, float vis, out vec3 light, out float sigma) {
  light = vec3(0.0);
  sigma = 0.0;
  nebulaIsoLight = vec3(0.0);
  float env, tSun;
  vec4 deep;
  vec3 hot;
  if (!nebulaBlobs(p, env, tSun, deep, hot)) return;
  vec3 here = nebulaGas(p, env, footprint);
  float probe = nebulaGas(p + lightDir * nebulaDetail.w * 0.6, env, footprint).x;
  nebulaShade(V, here, probe, tSun, vis, deep, hot, light, sigma);
}

#endif
