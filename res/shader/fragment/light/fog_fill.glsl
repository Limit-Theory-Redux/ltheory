#include fragment
#include gamma
#include math
#include space_fog
#include fog_grid
#include star_shadow

/* -- The space fog's media, per froxel ---------------------------------------------
   One texel of the froxel atlas (include/fog_grid) per froxel: what fills space at
   its centre, for light/fog_integrate to accumulate along the view rays.

   - the global haze: spaceFogDensity, thicker and thinner with the nebula's wisps
   - the local nebulae (NebulaCloudSystem): glowing gas and dark dust inside soft
     ellipsoids cut by carving blobs. The gas is folded into filaments and sheets
     and glows by itself, hottest where the star's light falls on it hard (a
     bright rim facing the star, a deeper colour shielded from it); the dust
     runs through it in lanes, dims what lies behind and scatters a little of the
     star's light
   - the ion storms (Modules/Weather): billowing lumps that glow in their own
     colour, pockets of charge in the lightning's, lit by the star on their
     sunward side (two probes toward it) and by their last strike
   - the dust of the rings and belts round the eye (AsteroidFieldSystem:
     dustFieldsNear), laid out like their rocks and lit past the star's
     shadow map, so the rocks, ships and stations carve light shafts into it;
     it thins out past the outermost cascade, so a far ring keeps its look

   Their shapes come from fogNoise, a tiling volume of noise baked once
   (fragment/gen/fog_noise), read with the hardware's trilinear filter and mips:
   noise finer than a froxel across gives its mean. World-space noise stays put
   as the camera flies: where the eye sits in each tiling is worked out on the
   CPU in double precision (hazeOrigin, nebulaOrigin).

   Each frame samples a froxel at another depth in its slice (grid.z) and blends
   it with what the froxel held the frame before (reprojected: the same point
   in space, where the previous frame's grid had it), so over a few frames each
   froxel holds the media averaged along its slice: no banding between slices,
   and noise along the view rays (finer than the slices far away) averages out
   instead of flickering. At the lower qualities (RenderCoreSystem:fogQuality)
   each frame fills only every other slice; the others keep their history.

   How far the haze in front veils this froxel's light is decided here, from
   the haze's density here over the distance from the eye (its noise is far
   coarser than the haze's reach, so that is close to the march's): the clouds'
   light is not veiled by the haze (they are the haze, thickened: a cloud far
   off stands out of it), the storms' only as far as the haze veils a surface
   (a storm is a thing in the haze, like a planet), and the nebula's colour fills
   the haze only until it has veiled spaceFogMax of what lies behind it (past
   that a far planet keeps 1 - spaceFogMax of itself: still a shape). With that,
   light/fog_segment and light/fog_integrate only add up.

   outColor: rgb the light the clouds and storms send toward the eye, per world
             unit (their dust's density times the light it scatters, the storms'
             veiled by the haze in front); a: the extinction of everything here,
             per world unit
   outHaze:  r the haze's own extinction; g of it, what scatters the star's light
             (the extinction times how much of the star's light reaches here past
             the planets, moons, ships, rocks and stations: the light shafts); b
             what scatters the nebula's colour (light/fog_integrate lights both
             per view ray)
----------------------------------------------------------------------------- */

layout(location = 1) out vec4 outHaze;

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;        // toward the star
    float wispContrast;   // how much the wisps thicken/thin the haze (0..1)
    vec3 lightColor;
    float time;           // seconds (wrapped): the storms' churn
    vec4 grid;            // xy froxels across the screen, z where in its slice each froxel is sampled (0..1),
                          // w which slices are filled this frame: -1 all, 0 or 1 the even or the odd ones
    vec4 hazeOrigin;      // xyz the eye in the haze's noise (cells), w world units per cell
    vec4 nebulaOrigin;    // xyz the eye in the nebulae's large forms (cells), w world units per cell
    vec4 nebulaDetail;    // xyz the eye in their fine filaments (cells), w world units per cell
    vec4 nebulaLook;      // x the gas's glow, y its opacity, z the dust's opacity, w how much dust
    vec4 occluders[8];    // camera-relative centre, radius: the bodies that shadow the star
    int occluderCount;
    int blobCount;        // local nebula and dust clouds
    int stormCount;       // ion storms
    float blobScatter;    // share of the star's light the nebulae's dust scatters
    float blobAmbient;    // share of the nebula's light it scatters
    float blobSelfShadow; // how deep the star's light reaches into a nebula
    float blobWisp;       // how much the gas gathers into filaments (0..1)
    float stormSun;       // how much of the star's light the storms' lumps catch
    vec4 blobPos[16];     // camera-relative centre, w: signed density (< 0 carves)
    vec4 blobRadii[16];   // xyz radii, world units
    vec4 blobColor[16];   // the gas's glow shielded from the star (deep)
    vec4 blobGlow[16];    // its glow in the star's full light (hot)
    vec4 storms[4];       // camera-relative centre, radius
    vec4 stormLook[4];    // x optical depth across the middle, y seed, z the flash (0..1)
    vec4 stormStrike[4];  // camera-relative point of the last strike, w the flash's reach
    vec4 stormTint;       // rgb the storms' own glow
    vec4 lightningColor;  // rgb
    // The star's shadow map (RenderCoreSystem:starShadows; see star_shadow.glsl)
    vec4 shadowR;
    vec4 shadowU;
    vec4 shadowF;
    vec4 shadowCascades[3]; // x, y: centre along R, U; z: half extent; w: world units per texel
    vec4 shadowInfo;        // x: cascades (0: off), y: texels per cascade side, w: depth bias (texels)
    // The dust of the rings and belts round the eye (AsteroidFieldSystem:dustFieldsNear)
    vec4 dustOrigin[2];     // camera-relative origin, w: the band's mid radius
    vec4 dustAxis[2];       // the plane's normal, w: half the band's width
    int dustFieldCount;
    float shaftDust;        // extinction per world unit where densest
    float dustAmbient;      // share of the nebula's light it scatters
    float dustReach;        // the outermost cascade's half extent: the dust thins out past it
    float dustPhaseMax;     // the most its forward lobe brightens it toward the star (x its mean)
    // The previous frame: its view-projection (rows, camera-relative to its eye) and
    // xyz the eye's move since (world units); w how much of its froxels to keep (0: none)
    vec4 prevViewProj[4];
    vec4 eyeMove;
};

#group 3
uniform sampler2D texShadow;      // light/shadow_depth
uniform sampler2D historyMedia;   // the previous frame's outColor (this pass's)
uniform sampler2D historyHaze;    // the previous frame's outHaze
uniform sampler3D fogNoise;       // fragment/gen/fog_noise: r smooth, g ridged, b billows, a smooth

// The noise volume at x (in its cells: it repeats every 8), for a froxel
// `footprint` cells across (its mip: finer noise gives its mean).
vec4 noiseAt(vec3 x, float footprint) {
  return textureLod(fogNoise, x * 0.125, log2(max(footprint * 16.0, 1.0)));
}

// --- The global haze -----------------------------------------------------------------
// Its density relative to spaceFogDensity at camera-relative p (mean 1).
float hazeMedium(vec3 p, float footprint) {
  float n = noiseAt(hazeOrigin.xyz + p / hazeOrigin.w, footprint / hazeOrigin.w).r;
  // Sharpen round the mean, so wisps have edges rather than a uniform mottle.
  float w = smoothstep(0.3, 0.7, n);
  return 1.0 + wispContrast * (2.0 * w - 1.0);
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

// Past the ships, rocks and stations: the star's shadow map at p (no surface, so
// no normal offset; a bilinear blend of four depth tests).
float casterShadow(vec3 p) {
  if (shadowInfo.x <= 0.0) return 1.0;
  float size = shadowInfo.y;
  int count = int(shadowInfo.x);
  for (int c = 0; c < 3; c++) {
    if (c >= count) break;
    vec4 cas = shadowCascades[c];
    vec3 ls = shadowLightSpace(p, shadowR.xyz, shadowU.xyz, shadowF.xyz);
    vec2 xy = (ls.xy - cas.xy) / cas.z;
    float edge = max(abs(xy.x), abs(xy.y));
    if (edge >= 0.97) continue;
    // Rows run with xy.y: the shadow pass writes clip-space +y to the atlas's
    // last row (texelFetch counts rows from the bottom), see directional.glsl
    vec2 tc = vec2(xy.x * 0.5 + 0.5, 0.5 + xy.y * 0.5) * size - 0.5;
    vec2 base = floor(tc);
    vec2 f = tc - base;
    float bias = shadowInfo.w * cas.w;
    vec4 lit;
    for (int k = 0; k < 4; k++) {
      ivec2 t = ivec2(clamp(base + vec2(float(k & 1), float(k >> 1)), vec2(0.0), vec2(size - 1.0)));
      t.x += c * int(size);
      lit[k] = ls.z - bias <= texelFetch(texShadow, t, 0).x ? 1.0 : 0.0;
    }
    float vis = mix(mix(lit.x, lit.y, f.x), mix(lit.z, lit.w, f.x), f.y);
    if (c == count - 1) vis = mix(vis, 1.0, smoothstep(0.85, 0.97, edge));
    return vis;
  }
  return 1.0;
}

// --- The dust of rings and belts ---------------------------------------------------------
// How dense the fields' dust is at p, 0..1 (the densest field's): laid out like
// their rocks (AsteroidBeltDataComponent:densityAt), a triangle across the band's
// width and a gaussian across its plane.
float fieldDust(vec3 p) {
  float best = 0.0;
  for (int i = 0; i < 2; i++) {
    if (i >= dustFieldCount) break;
    vec3 q = p - dustOrigin[i].xyz;
    vec3 n = dustAxis[i].xyz;
    float h = dot(q, n);
    float r = length(q - n * h);
    float halfW = dustAxis[i].w;
    float across = 1.0 - abs(r - dustOrigin[i].w) / halfW;
    if (across <= 0.0) continue;
    float sigma = 0.16 * halfW;
    best = max(best, across * exp(-0.5 * (h * h) / (sigma * sigma)));
  }
  return best;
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

// The nebulae's gas at p, for `env` of cloud there (the blobs' profiles): its
// large forms and the filaments warped by them. Returns x the gas (thickest
// along the ridged noise's creases, eroded at the cloud's ragged edge), y the
// dust (lanes where the second large field runs high, soft-edged, frayed by
// the fine one), z a patchiness for the colour (0..1).
vec3 nebulaGas(vec3 p, float env, float footprint) {
  vec4 big = noiseAt(nebulaOrigin.xyz + p / nebulaOrigin.w, footprint / nebulaOrigin.w);
  vec3 warp = vec3(big.a - 0.5, big.r - 0.5, big.a - big.r) * 1.5;
  vec4 fine = noiseAt(nebulaDetail.xyz + p / nebulaDetail.w + warp, footprint / nebulaDetail.w);
  float ridge = smoothstep(0.35, 0.85, mix(big.g, fine.g, 0.65));
  // Ragged where the cloud thins out: the large forms eat into its edge
  float body = smoothstep(0.15, 0.75, env * (0.6 + 0.9 * big.r));
  float gas = env * body * mix(1.0, 3.2 * ridge * ridge * ridge, blobWisp);
  float dust = env * nebulaLook.w * smoothstep(0.53, 0.73, big.a + 0.35 * (fine.r - 0.5));
  return vec3(gas, dust, clamp(0.5 + 0.9 * (fine.a - 0.5) + 0.6 * (big.r - 0.5), 0.0, 1.0));
}

// --- Ion storms ------------------------------------------------------------------------
// The cloud at q (the storm's own space: the unit sphere), 0..1: big lumps folded by finer
// ones, churning, thinning out to the edge, torn into wisps at the finest scale. `fine` is the
// froxel's size in the storm's radii: noise finer than it gives its mean. `wisps` false
// leaves the wisps out (the probes toward the star: their shade is soft anyway).
float stormCloud(vec3 q, float seed, float fine, bool wisps) {
  float r2 = dot(q, q);
  if (r2 >= 1.0) return 0.0;
  vec3 drift = vec3(0.07, 0.03, -0.05) * time;
  vec3 so = vec3(seed, seed * 0.73 + 17.0, seed * 1.37 + 31.0);
  vec3 w = q * 2.0 + drift + seed;
  vec4 warp = noiseAt(q * 3.1 + so, fine * 3.1);
  w += 0.35 * vec3(warp.r, warp.a, warp.g);
  float n = 0.72 * noiseAt(w, fine * 2.0).r + 0.28 * noiseAt(w * 2.7 - drift, fine * 5.4).a;
  float body = 1.0 - r2;
  float d = smoothstep(0.34, 0.6, n * (0.55 + 0.6 * body) + 0.22 * body) * smoothstep(0.0, 0.25, body);
  if (!wisps) return d * mix(1.0, 0.45, 0.6 * (1.0 - d));
  // Wisps: the lumps' edges eaten away in streaks.
  float wisp = smoothstep(0.2, 0.7, noiseAt(w * vec3(31.0, 11.0, 31.0) + drift * 5.0, fine * 62.0).r);
  return d * mix(1.0, wisp, 0.6 * (1.0 - d));
}

// Pockets of charge through the storm, 0..1: where the cloud glows in the lightning's colour.
float stormCharge(vec3 q, float seed, float fine) {
  return smoothstep(0.55, 0.8, noiseAt(q * 1.6 + seed + vec3(0.0, 0.02, 0.0) * time, fine * 1.6).a);
}

// The froxel along view ray V between t0 and t1 as the previous frame's grid
// held it (the same point in space, where that frame's grid had it); false
// where that frame didn't see it, or held something that isn't a number.
bool history(vec3 V, float t0, float t1, vec2 cells, out vec4 hm, out vec4 hh) {
  hm = vec4(0.0);
  hh = vec4(0.0);
  if (eyeMove.w <= 0.0) return false;
  vec4 q = vec4(V * mix(t0, t1, 0.5) + eyeMove.xyz, 1.0);
  vec4 clip = vec4(dot(prevViewProj[0], q), dot(prevViewProj[1], q), dot(prevViewProj[2], q), dot(prevViewProj[3], q));
  if (clip.w <= 0.0) return false;
  vec2 at = clip.xy / clip.w * 0.5 + 0.5;
  float w = fogGridSliceOf(length(q.xyz)) - 0.5; // froxel centres
  if (!(all(greaterThanEqual(at, vec2(0.0))) && all(lessThanEqual(at, vec2(1.0))) && w >= -0.5 && w <= float(fogGridSlices) - 0.5)) return false;
  float k0 = floor(clamp(w, 0.0, float(fogGridSlices) - 1.0));
  int k = int(k0);
  int k1 = min(k + 1, fogGridSlices - 1);
  float f = clamp(w - k0, 0.0, 1.0);
  vec2 a0 = fogGridAtlasUV(at, k, cells), a1 = fogGridAtlasUV(at, k1, cells);
  hm = mix(textureLod(historyMedia, a0, 0.0), textureLod(historyMedia, a1, 0.0), f);
  hh = mix(textureLod(historyHaze, a0, 0.0), textureLod(historyHaze, a1, 0.0), f);
  // A history that isn't a number (NaN fails x == x) is dropped: blended in, it would stay forever.
  return all(equal(hm, hm)) && all(equal(hh, hh));
}

void main() {
  // This froxel: its tile is its slice, its place in the tile its place on screen.
  vec2 cells = grid.xy;
  vec2 texel = floor(uv * cells * vec2(float(fogGridTilesX), float(fogGridTilesY)));
  vec2 tile = floor(texel / cells);
  int slice = int(tile.y) * fogGridTilesX + int(tile.x);
  vec2 xy = (texel - tile * cells + 0.5) / cells;

  // Its view ray (as vertex/fullscreen_ray's: camera-relative, rotation only)
  vec4 near = mProjInv * vec4(xy * 2.0 - 1.0, -1.0, 1.0);
  vec3 V = normalize(mat3(mViewInv) * (near.xyz / near.w));

  float t0 = fogGridDistOf(float(slice));
  float t1 = fogGridDistOf(float(slice) + 1.0);

  // A slice this frame leaves alone keeps what it held
  vec4 hm, hh;
  bool kept = history(V, t0, t1, cells, hm, hh);
  if (kept && grid.w >= 0.0 && (slice & 1) != int(grid.w)) {
    outColor = hm;
    outHaze = hh;
    return;
  }

  float t = mix(t0, t1, grid.z);
  vec3 p = V * t;
  // The froxel's size across (one froxel of the screen at t): finer noise is its
  // mean. Along its slice the jitter and the history average it.
  float footprint = t * 2.0 / (cells.y * mProj[1][1]);

  // The star's light here
  float vis = bodyShadow(p);
  if (vis > 0.0) vis *= casterShadow(p);

  float sigmaHaze = spaceFogDensity * hazeMedium(p, footprint);

  vec3 light = vec3(0.0);
  float sigma = sigmaHaze;

  // The local nebulae
  if (blobCount > 0) {
    // The blobs here: how much cloud (their profiles), its colours and how deep
    // in it from the star (each blob's dust toward the star, its mean profile a half)
    float env = 0.0, tau = 0.0;
    vec3 deep = vec3(0.0), hot = vec3(0.0);
    for (int i = 0; i < 16; i++) {
      if (i >= blobCount) break;
      float w = blobPos[i].w;
      if (w <= 0.0) continue;
      float e = w * blobProfile(i, p);
      if (e <= 1e-4) continue;
      env += e;
      deep += e * blobColor[i].rgb;
      hot += e * blobGlow[i].rgb;
      tau += w * 0.5 * blobExit(i, p, lightDir);
    }
    if (env > 0.0) {
      deep /= env;
      hot /= env;
      env *= blobCarve(p);
      // Light scattered many times inside reaches deeper than the direct beam:
      // a third of it falls off four times slower.
      tau *= blobSelfShadow * spaceFogDensity;
      float tSun = mix(exp(-tau), exp(-0.25 * tau), 0.35);

      vec3 here = nebulaGas(p, env, footprint);
      float gas = here.x, dust = here.y;
      // The gas's own forms shade it too: a short probe toward the star finds
      // whether this is the near side of a filament (crisp, lit) or its lee.
      float probe = nebulaGas(p + lightDir * nebulaDetail.w * 0.6, env, footprint).x;
      float lit = tSun * vis * exp(-1.6 * blobSelfShadow * max(probe - 0.35 * gas, 0.0));

      // The gas glows by itself where the star's light ionizes it: mostly dim,
      // bright and hot along the rims facing the star, the bright parts where it
      // is densest (it glows with its density squared, per unit of it).
      float ion = 0.25 + 1.4 * lit * lit;
      float heat = clamp(smoothstep(0.15, 0.7, lit) * (0.3 + 1.2 * here.z), 0.0, 1.0);
      vec3 hue = mix(deep, hot, heat);
      hue = mix(vec3(dot(hue, vec3(0.2126, 0.7152, 0.0722))), hue, 0.75);
      vec3 glow = hue * (nebulaLook.x * ion * min(gas, 2.5));
      // The dust scatters a little of the star's light, forward, and the nebula's
      float c = dot(V, lightDir);
      const float g = 0.4;
      float phase = 0.7 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5) + 0.3;
      vec3 sunLight = lightColor * nebulaLightTint(lightDir, spaceLightTint);
      vec3 dustTint = mix(vec3(dot(deep, vec3(0.3333))), deep, 0.3) * 0.6;
      vec3 dustLight = (sunLight * (blobScatter * phase * lit) + spaceFogColor(V) * blobAmbient) * dustTint;

      light += spaceFogDensity * (gas * glow + dust * dustLight);
      sigma += spaceFogDensity * (gas * nebulaLook.y + dust * nebulaLook.z);
    }
  }

  // The rings' and belts' dust round the eye: only within the shadow map's reach
  // (past it a ring keeps its own look; the dust would turn it into a wall)
  if (dustFieldCount > 0 && shaftDust > 0.0 && t < 1.5 * dustReach) {
    float dens = shaftDust * fieldDust(p) * (1.0 - smoothstep(0.8 * dustReach, 1.5 * dustReach, t));
    if (dens > 0.0) {
      // A milder forward lobe than the clouds' (Henyey-Greenstein, mean 1), so
      // looking toward the star doesn't flood the view
      const float g = 0.3;
      float phase = min((1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * dot(V, lightDir), 1.5), dustPhaseMax);
      vec3 sunLight = lightColor * nebulaLightTint(lightDir, spaceLightTint);
      light += dens * (sunLight * (phase * vis) + spaceFogColor(V) * dustAmbient);
      sigma += dens;
    }
  }

  // The ion storms
  vec3 stormLight = vec3(0.0);
  for (int k = 0; k < 4; k++) {
    if (k >= stormCount) break;
    vec3 c = storms[k].xyz;
    float R = storms[k].w;
    vec3 q = (p - c) / R;
    if (dot(q, q) >= 1.0) continue;
    float seed = stormLook[k].y;
    float fine = footprint / R;
    float d = stormCloud(q, seed, fine, true);
    if (d <= 0.0) continue;
    float sigmaS = stormLook[k].x / (2.0 * R) * d; // so stormLook.x is the depth across the middle
    float flash = stormLook[k].z;
    vec3 sp = p - stormStrike[k].xyz;
    float reach = stormStrike[k].w;
    float lit = flash * exp(-dot(sp, sp) / (reach * reach));
    // Two probes toward the star: the lump's own shade, and the lumps beyond it.
    float sigmaR = stormLook[k].x / 2.0;
    // (Their shade is soft: the finest noise gives its mean.)
    float probeFine = max(fine, 0.07);
    float nearD = stormCloud(q + lightDir * 0.06, seed, probeFine, false);
    float farD = stormCloud(q + lightDir * 0.25, seed, probeFine, false);
    float sun = exp(-sigmaR * (nearD * 0.06 + farD * 0.19)) * vis;
    // Thick lumps glow and catch the star; the thin gas between them stays dark.
    float charge = stormCharge(q, seed, fine);
    vec3 own = mix(stormTint.rgb, lightningColor.rgb * 0.8, 0.6 * charge);
    vec3 glow = own * (0.03 + 1.2 * d * d * d) + lightColor * stormSun * sun * d;
    stormLight += sigmaS * (glow + lightningColor.rgb * (lit * 12.0 + flash * 0.5));
    sigma += sigmaS;
  }

  // The haze between the eye and here, and what of it still veils a surface
  float floorT = 1.0 - spaceFogMax;
  float hazeT = exp(-sigmaHaze * t);
  float fill = floorT > 0.0 ? smoothstep(floorT * 0.85, floorT * 1.15, hazeT) : 1.0;
  vec4 media = vec4(light + stormLight * max(hazeT, floorT), sigma);
  vec4 haze = vec4(sigmaHaze, sigmaHaze * vis, sigmaHaze * fill, 0.0);

  // Blended with the same place in the previous frame's grid
  if (kept) {
    media = mix(media, hm, eyeMove.w);
    haze = mix(haze, hh, eyeMove.w);
  }
  outColor = media;
  outHaze = haze;
}
