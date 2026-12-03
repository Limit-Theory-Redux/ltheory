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
     colour, streaks of charge in the lightning's, a ragged edge, lit by the star
     on their sunward side (two probes toward it: bright rims) and by their last
     strike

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
    vec4 shadowCascades[2]; // x, y: centre along R, U; z: half extent; w: world units per texel
    vec4 shadowInfo;        // x: on (> 0), y: texels per cascade side, w: depth bias (texels)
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

#include nebula

// --- The global haze -----------------------------------------------------------------
// Its density relative to spaceFogDensity at camera-relative p (mean 1).
float hazeMedium(vec3 p, float footprint) {
  float n = noiseAt(hazeOrigin.xyz + p / hazeOrigin.w, footprint / hazeOrigin.w).r;
  // Sharpen round the mean, so wisps have edges rather than a uniform mottle.
  float w = smoothstep(0.3, 0.7, n);
  return 1.0 + wispContrast * (2.0 * w - 1.0);
}

// --- The star's light at a point -------------------------------------------------------
// Past the ships, rocks and stations: the star's shadow map at p (no surface, so
// no normal offset; a bilinear blend of four depth tests).
float casterShadow(vec3 p) {
  if (shadowInfo.x <= 0.0) return 1.0;
  float size = shadowInfo.y;
  for (int c = 0; c < 2; c++) {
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
    if (c == 1) vis = mix(vis, 1.0, smoothstep(0.85, 0.97, edge));
    return vis;
  }
  return 1.0;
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
  // Cauliflower lumps: the smooth noise folded with the billows
  vec4 lumps = noiseAt(w, fine * 2.0);
  float n = 0.72 * mix(lumps.r, lumps.b, 0.55) + 0.28 * noiseAt(w * 2.7 - drift, fine * 5.4).a;
  // A ragged silhouette: the large forms eat into the sphere's edge
  float body = 1.0 - r2;
  float edge = body - 0.35 * (warp.a - 0.5) - 0.25 * (lumps.a - 0.5);
  float d = smoothstep(0.4, 0.62, n * (0.55 + 0.6 * body) + 0.22 * body) * smoothstep(0.0, 0.3, edge);
  if (!wisps) return d * mix(1.0, 0.45, 0.6 * (1.0 - d));
  // Wisps: the lumps' edges eaten away in streaks.
  float wisp = smoothstep(0.2, 0.7, noiseAt(w * vec3(31.0, 11.0, 31.0) + drift * 5.0, fine * 62.0).r);
  return d * mix(1.0, wisp, 0.6 * (1.0 - d));
}

// Charge through the storm, 0..1: filaments along the ridged noise's creases (ion
// streaks), where the cloud glows in the lightning's colour.
float stormCharge(vec3 q, float seed, float fine) {
  vec4 n = noiseAt(q * 1.6 + seed + vec3(0.0, 0.02, 0.0) * time, fine * 1.6);
  return smoothstep(0.62, 0.86, n.g) * smoothstep(0.35, 0.65, n.a);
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
    vec3 nebLight;
    float nebSigma;
    nebulaMedia(p, V, footprint, vis, nebLight, nebSigma);
    light += nebLight;
    sigma += nebSigma;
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
    float sigmaS = 0.7 * stormLook[k].x / (2.0 * R) * d; // stormLook.x: the depth across the middle (gaps open between the lumps)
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
    vec3 own = mix(stormTint.rgb, lightningColor.rgb, 0.75 * charge);
    // Like the nebulae: dim inside, bright where the star's light reaches its lumps (rims), and
    // along the charged streaks
    vec3 glow = own * (0.02 + 1.2 * d * d * d + 1.5 * charge * d) + lightColor * stormSun * (0.4 + 1.6 * sun * sun) * sun * d;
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
