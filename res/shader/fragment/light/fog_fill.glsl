#include fragment
#include gamma
#include math
#include space_fog
#include fog_grid
#include star_shadow
#include field_band

/* -- The space fog's media, per froxel ---------------------------------------------
   One texel of the froxel atlas (include/fog_grid) per froxel: what fills space at
   its centre, for light/fog_integrate to accumulate along the view rays.

   - the global haze: spaceFogDensity and spaceNearSigma, thicker and thinner with the nebula's wisps
   - the dust clouds (NebulaCloudSystem, include/dust_cloud): real dust, baked into
     a volume of its own per cloud, that glows nowhere and is lit by the star
   - the blobs (include/nebula): soft ellipsoids of glowing gas folded into filaments
     and sheets, or of dust lit as the clouds' is (an asteroid field's rubble pockets)
   - the ion storms (Modules/Weather, include/storm): thin charged gas that glows by
     itself, baked into a volume of its own per storm, brightest in its fronts and
     along its currents, and lit from within by its lightning
   - the dust of the planets' rings round the eye (AsteroidFieldSystem:
     dustFieldsNear), laid out like their rocks and lit past the star's
     shadow map, so the rocks, ships and stations carve light shafts into it;
     it thins out past the outermost cascade, so a far ring keeps its look

   Their shapes come from fogNoise, a tiling volume of noise baked once
   (fragment/gen/fog_noise), read with the hardware's trilinear filter and mips:
   noise finer than a froxel across gives its mean. World-space noise stays put
   as the camera flies: where the eye sits in each tiling is worked out on the
   CPU in double precision (hazeOrigin, nebulaOrigin).

   Each frame samples a froxel at another depth in its slice (grid.z, offset per
   froxel so that neighbours sample different depths) and blends
   it with what the froxel held the frame before (reprojected: the same point
   in space, where the previous frame's grid had it), so over a few frames each
   froxel holds the media averaged along its slice: no banding between slices,
   and noise along the view rays (finer than the slices far away) averages out
   instead of flickering. At the lower qualities (RenderCoreSystem:fogQuality)
   each frame fills only every other slice; the others keep their history.

   How far the haze in front veils this froxel's light is decided here, by the
   distance from the eye alone (include/haze_depth): the clouds'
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
             per view ray); a how much of outColor's light the media send out
             alike in every direction (their dust's scattering without its
             forward lobe, over outColor's: light/global `cloudLight` lights the
             surfaces round them with it)
----------------------------------------------------------------------------- */

layout(location = 1) out vec4 outHaze;

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;        // toward the star
    float wispContrast;   // how much the wisps thicken/thin the haze (0..1)
    vec3 lightColor;
    int dustCount;        // dust clouds
    vec4 grid;            // xy froxels across the screen, z where in its slice each froxel is sampled (0..1),
                          // w which slices are filled this frame: -1 all, 0 or 1 the even or the odd ones
    vec4 hazeOrigin;      // xyz the eye in the haze's noise (cells), w world units per cell
    vec4 nebulaOrigin;    // xyz the eye in the nebulae's large forms (cells), w world units per cell
    vec4 nebulaDetail;    // xyz the eye in their fine filaments (cells), w world units per cell
    vec4 nebulaLook;      // x the gas's glow, y its opacity, z the dust's opacity, w how much dust
    vec4 occluders[8];    // camera-relative centre, radius: the bodies that shadow the star
    int occluderCount;
    int blobCount;        // soft ellipsoids of gas or dust
    float blobScatter;    // share of the star's light the nebulae's dust scatters
    float blobAmbient;    // share of the nebula's light it scatters
    float blobSelfShadow; // how deep the star's light reaches into a nebula
    float blobWisp;       // how much the gas gathers into filaments (0..1)
    vec4 blobPos[16];     // camera-relative centre, w: signed density (< 0 carves)
    vec4 blobRadii[16];   // xyz radii, world units
    vec4 blobColor[16];   // the gas's glow shielded from the star (deep), w 1 where it is dust
    vec4 blobGlow[16];    // its glow in the star's full light (hot)
    // The star's shadow map (RenderCoreSystem:starShadows; see star_shadow.glsl)
    vec4 shadowR;
    vec4 shadowU;
    vec4 shadowF;
    vec4 shadowCascades[3]; // x, y: centre along R, U; z: half extent; w: world units per texel
    vec4 shadowInfo;        // x: cascades (0: off), y: texels per cascade side, w: depth bias (texels)
    // The dust of the rings round the eye (AsteroidFieldSystem:dustFieldsNear)
    vec4 dustOrigin[2];     // camera-relative origin, w: the band's mid radius
    vec4 dustAxis[2];       // the plane's normal, w: half the band's width
    vec4 dustSigma;         // x, y: each band's spread across its plane (AsteroidBeltData:getSigma)
    int dustFieldCount;
    float shaftDust;        // extinction per world unit where densest
    float dustAmbient;      // share of the nebula's light it scatters
    float dustReach;        // the outermost cascade's half extent: the dust thins out past it
    float dustPhaseMax;     // the most its forward lobe brightens it toward the star (x its mean)
    // The previous frame: its view-projection (rows, camera-relative to its eye) and
    // xyz the eye's move since (world units); w how much of its froxels to keep (0: none)
    vec4 prevViewProj[4];
    vec4 eyeMove;
    // The dust clouds (include/dust_cloud)
    vec4 dustPos[4];
    vec4 dustX[4];
    vec4 dustY[4];
    vec4 dustZ[4];
    vec4 dustSun[4];
    vec4 dustSeed[4];
    vec4 dustLook[4];
    // The ion storms (include/storm)
    vec4 stormPos[4];
    vec4 stormX[4];
    vec4 stormY[4];
    vec4 stormZ[4];
    vec4 stormSeed[4];
    vec4 stormLook[4];
    vec4 stormThin[4];
    vec4 stormMiddle[4];
    vec4 stormDense[4];
    vec4 stormBolt[4];
    vec4 stormLit[4];
    int stormCount;
    int gravelCount;
    float hazeForms;        // how much of its banks and wisps the haze shows (0: even all over)
    float gravelTint;       // how much of the nebula's colour the star's light has in it (0: the star's own)
    // The dust of the dense fields of rocks (AsteroidFieldSystem:gravelDust)
    vec4 gravelPos[2];      // camera-relative centre, w: how far out it reaches
    vec4 gravelLook[2];     // x how far up and down it reaches, y its extinction (mean), z the size of its clouds, w seed
    vec4 gravelLight;       // x how much of the star's light it scatters, y of the sky's, z its most toward the star
                            // (x its mean), w how torn it is
};

#group 3
uniform sampler2D texShadow;      // light/shadow_depth
uniform sampler2D historyMedia;   // the previous frame's outColor (this pass's)
uniform sampler2D historyHaze;    // the previous frame's outHaze
uniform sampler3D fogNoise;       // fragment/gen/fog_noise: r smooth, g ridged, b billows, a smooth
uniform sampler3D dustDensity;    // fragment/gen/dust_cloud
uniform sampler3D dustLight;      // fragment/gen/dust_cloud_light

#group 1
uniform sampler3D stormGas;       // fragment/gen/storm

#include nebula
#include dust_cloud
#include storm

// --- The global haze -----------------------------------------------------------------
// Its density relative to spaceFogDensity at camera-relative p (mean 1).
float hazeMedium(vec3 p, float footprint) {
  float n = noiseAt(hazeOrigin.xyz + p / hazeOrigin.w, footprint / hazeOrigin.w).r;
  // Sharpen round the mean, so wisps have edges rather than a uniform mottle.
  float w = smoothstep(0.3, 0.7, n);
  return 1.0 + wispContrast * (2.0 * w - 1.0);
}

// The haze's banks: how dense it is at p, some thousands of km across and torn into billows of hundreds: gas whose
// density varies by factors, so that dark lanes and bright shreds stand before the star. (Mean about 1. The noise is
// the same volume in smaller cells: whole multiples, so it stays where it lies.)
float hazeBanks(vec3 p, float footprint) {
  vec3 q = hazeOrigin.xyz + p / hazeOrigin.w;
  float f = footprint / hazeOrigin.w;
  vec4 large = noiseAt(q * 6.0, f * 6.0);
  vec4 torn = noiseAt(q * 23.0 + 2.5 * (large.rga - 0.5), f * 23.0);
  float shape = 3.4 * (large.r - 0.5) + 2.2 * (large.a - 0.5) + 2.6 * (torn.r - 0.5) + 1.6 * (torn.g - 0.42);
  return min(0.4 * exp(3.2 * shape), 8.0);
}

// The haze near the eye in wisps of tens of km, with clear space between (mean about 1).
float hazeWisps(vec3 p, float footprint) {
  vec3 q = hazeOrigin.xyz + p / hazeOrigin.w;
  float f = footprint / hazeOrigin.w;
  // Bent by larger forms, or the noise's own grid would show
  vec3 bent = noiseAt(q * 170.0, f * 170.0).rga - 0.5;
  vec4 n = noiseAt(q * 700.0 + 7.0 * bent, f * 700.0);
  return 0.15 + 2.6 * smoothstep(0.45, 0.85, n.g) * smoothstep(0.3, 0.6, n.r);
}

// How bright the star's light is at p after the banks between (mean about 1): a bank is bright on the side
// toward the star and dark behind.
float hazeShade(vec3 p, float footprint) {
  float between = 0.5 * hazeBanks(p + lightDir * 90.0, footprint) + 0.5 * hazeBanks(p + lightDir * 300.0, footprint);
  return 0.1 + 1.7 * exp(-1.1 * between);
}

// --- The star's light at a point -------------------------------------------------------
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

// The share of a froxel the star reaches past them: looked at in four places apart across it and along its slice.
// A rock smaller than the froxel shades its share of it; at one place it would shade all of it, a dark dot.
float casterShare(vec3 V, float t0, float t1, float offset, float footprint) {
  if (shadowInfo.x <= 0.0) return 1.0;
  vec3 side = normalize(cross(V, abs(V.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  vec3 up = cross(side, V);
  float sum = 0.0;
  for (int i = 0; i < 4; i++) {
    vec2 across = (vec2(float(i & 1), float(i >> 1)) - 0.5) * footprint;
    sum += casterShadow(V * mix(t0, t1, (float((i * 3) & 3) + offset) * 0.25) + side * across.x + up * across.y);
  }
  return 0.25 * sum;
}

// --- The dust of the rings -----------------------------------------------------------------
// How dense the fields' dust is at p, 0..1 (the densest field's): laid out like
// their rocks (AsteroidBeltRenderer.generateBeltAsteroids), a triangle across the band's
// width and a gaussian across its plane.
float fieldDust(vec3 p) {
  float best = 0.0;
  for (int i = 0; i < 2; i++) {
    if (i >= dustFieldCount) break;
    best = max(best, fieldBand(p - dustOrigin[i].xyz, dustAxis[i].xyz, dustOrigin[i].w, dustAxis[i].w,
                               dustSigma[i]));
  }
  return best;
}

// How thick a dense field's dust is at p (x its mean extinction): torn clouds with clear lanes between, thinning
// out to nothing at the field's edge.
float gravelDust(int i, vec3 p, float footprint) {
  vec3 q = p - gravelPos[i].xyz;
  vec3 r = q / vec3(gravelPos[i].w, gravelLook[i].x, gravelPos[i].w);
  float edge = 1.0 - dot(r, r);
  if (edge <= 0.0) return 0.0;
  // From its own middle, small numbers: the noise stays sharp anywhere in the system
  vec3 c = q / gravelLook[i].z + gravelLook[i].w;
  float f = footprint / gravelLook[i].z;
  vec4 large = noiseAt(c, f);
  vec4 torn = noiseAt(c * 3.7 + 1.6 * (large.rga - 0.5), f * 3.7);
  vec4 fine = noiseAt(c * 13.0 + 2.2 * (torn.rga - 0.5), f * 13.0);
  float shape = 3.0 * (large.r - 0.5) + 2.4 * (torn.r - 0.5) + 1.8 * (torn.g - 0.42) + 1.4 * (fine.r - 0.5);
  return min(edge * exp(gravelLight.w * shape), 5.0);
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

const int WITHIN = 4;   // looks at a cloud or storm along a slice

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

  // Each froxel at its own offset from the frame's (interleaved gradient noise over
  // its place in the atlas): with one offset for all, neighbouring froxels sample
  // the same part of their slices, and a whole patch of the cloud brightens and
  // dims from frame to frame; apart, the froxels' errors are grain the history and
  // the grid's filtering average out
  float own = fract(52.9829189 * fract(dot(texel, vec2(0.06711056, 0.00583715))));
  float offset = fract(grid.z + own);
  float t = mix(t0, t1, offset);
  vec3 p = V * t;
  // The froxel's size across (one froxel of the screen at t): finer noise is its
  // mean. Along its slice the jitter and the history average it.
  float froxel = 2.0 / (cells.y * mProj[1][1]);
  float footprint = t * froxel;

  // The star's light here
  float vis = bodyShadow(p);
  float cast = casterShare(V, t0, t1, offset, footprint);
  vis *= cast;

  // The haze's forms no finer than the slice is deep: finer ones would come out as grain
  float coarse = max(footprint, 0.5 * (t1 - t0));
  float medium = hazeMedium(p, footprint);
  float banks = 1.0, wisps = 1.0;
  if (hazeForms > 0.0) {
    banks = mix(1.0, hazeBanks(p, coarse), hazeForms);
    wisps = mix(1.0, hazeWisps(p, coarse), hazeForms);
  }
  float sigmaHaze = banks * (spaceFogDensity * medium * spaceHazeReach(t) + spaceNearSigma(t) * wisps);
  // Its star's light by the banks before it, its light from all round by how deep in a bank it is
  float shade = spaceHaze * hazeForms > 0.0 ? mix(1.0, hazeShade(p, coarse), hazeForms) : 1.0;
  float open = mix(1.45, 0.45, smoothstep(0.2, 2.5, banks));

  vec3 light = vec3(0.0);
  vec3 iso = vec3(0.0);
  float sigma = sigmaHaze;

  // The local nebulae
  if (blobCount > 0) {
    vec3 nebLight;
    float nebSigma;
    nebulaMedia(p, V, footprint, vis, nebLight, nebSigma);
    light += nebLight;
    iso += nebulaIsoLight;
    sigma += nebSigma;
  }

  // The dust clouds, as fine as they are baked (light/fog_detail adds what is finer). A slice is
  // much deeper than a froxel is wide, and a cloud differs along it: one look at it anywhere would
  // be a gamble, and the froxel would brighten and dim from frame to frame. So the part of the
  // slice inside the cloud's box is looked at in WITHIN places, evenly apart.
  vec3 sunLight = vec3(0.0), sky = vec3(0.0);
  bool lit = false;
  for (int k = 0; k < 4; k++) {
    if (k >= dustCount) break;
    vec3 along = vec3(dot(V, dustX[k].xyz), dot(V, dustY[k].xyz), dot(V, dustZ[k].xyz));
    vec2 inside = withBox(vec2(1e30, -1e30), dustLocal(k, vec3(0.0)), along,
                          vec3(dustX[k].w, dustY[k].w, dustZ[k].w), dustPos[k].w);
    inside = vec2(max(inside.x, t0), min(inside.y, t1));
    if (inside.y <= inside.x) continue;
    if (!lit) {
      sunLight = lightColor * nebulaLightTint(lightDir, spaceLightTint);
      sky = spaceFogColor(V);
      lit = true;
    }
    float share = (inside.y - inside.x) / ((t1 - t0) * float(WITHIN));
    for (int i = 0; i < WITHIN; i++) {
      float at = mix(inside.x, inside.y, (float(i) + offset) / float(WITHIN));
      vec3 u = dustLocal(k, V * at);
      float dens = dustBaked(k, u, at * froxel / dustPos[k].w);
      if (dens <= 0.0) continue;
      float s = share * dens * dustDepth(k) / dustPos[k].w;
      vec3 even;
      light += s * dustGlow(k, u, dens, V, sunLight * (cast * bodyShadow(V * at)), sky, even);
      iso += s * even;
      sigma += s;
    }
  }

  // The rings' dust round the eye: only within the shadow map's reach
  // (past it a ring keeps its own look; the dust would turn it into a wall)
  if (dustFieldCount > 0 && shaftDust > 0.0 && t < 1.5 * dustReach) {
    float dens = shaftDust * fieldDust(p) * (1.0 - smoothstep(0.8 * dustReach, 1.5 * dustReach, t));
    if (dens > 0.0) {
      // A milder forward lobe than the clouds' (Henyey-Greenstein, mean 1), so
      // looking toward the star doesn't flood the view
      const float g = 0.3;
      float phase = min((1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * dot(V, lightDir), 1.5), dustPhaseMax);
      // The grains' share of the star's light, spread over the sphere (include/dust_cloud)
      vec3 grains = 0.25 * dustGrain * lightColor * nebulaLightTint(lightDir, spaceLightTint);
      light += dens * (grains * (phase * vis) + spaceFogColor(V) * dustAmbient);
      iso += dens * (grains * vis + spaceFogColor(V) * dustAmbient);
      sigma += dens;
    }
  }

  // The dust of the dense fields of rocks: the star's light through it, dimmed by the clouds between, cut by the
  // rocks' shadows
  for (int k = 0; k < 2; k++) {
    if (k >= gravelCount) break;
    // Looked at in several places along the slice, evenly apart, as the dust clouds are
    float dens = 0.0;
    float fine = max(footprint, 0.5 * (t1 - t0) / float(WITHIN));
    for (int i = 0; i < WITHIN; i++) {
      dens += gravelDust(k, V * mix(t0, t1, (float(i) + offset) / float(WITHIN)), fine) / float(WITHIN);
    }
    if (dens <= 0.0) continue;
    float s = dens * gravelLook[k].y;
    float cell = gravelLook[k].z;
    float before = gravelDust(k, p + lightDir * 0.25 * cell, coarse) * 0.4 * cell
                 + gravelDust(k, p + lightDir * 0.9 * cell, coarse) * 1.0 * cell;
    float through = exp(-gravelLook[k].y * before);
    const float g = 0.45;
    float phase = min((1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * dot(V, lightDir), 1.5), gravelLight.z);
    vec3 grains = 0.25 * gravelLight.x * dustGrain * lightColor
      * mix(vec3(1.0), nebulaLightTint(lightDir, spaceLightTint), gravelTint) * (vis * through);
    vec3 dim = spaceFogColor(V) * gravelLight.y;
    light += s * (grains * phase + dim);
    iso += s * (grains + dim);
    sigma += s;
  }

  // The ion storms, as the dust clouds
  vec3 stormSum = vec3(0.0);
  for (int k = 0; k < 4; k++) {
    if (k >= stormCount) break;
    vec3 along = vec3(dot(V, stormX[k].xyz), dot(V, stormY[k].xyz), dot(V, stormZ[k].xyz));
    vec2 inside = withBox(vec2(1e30, -1e30), stormLocal(k, vec3(0.0)), along,
                          vec3(stormX[k].w, stormY[k].w, stormZ[k].w), stormPos[k].w);
    inside = vec2(max(inside.x, t0), min(inside.y, t1));
    if (inside.y <= inside.x) continue;
    float share = (inside.y - inside.x) / ((t1 - t0) * float(WITHIN));
    for (int i = 0; i < WITHIN; i++) {
      float at = mix(inside.x, inside.y, (float(i) + offset) / float(WITHIN));
      vec3 q = V * at, u = stormLocal(k, q);
      vec2 gas = stormSoft(k, u, at * froxel / stormPos[k].w);
      if (gas.x + gas.y <= 1e-4) continue;
      vec3 sun = lightColor * (cast * bodyShadow(q));
      stormSum += share * stormGlow(k, u, gas.x, gas.y, stormShade(k, u), V, sun);
      sigma += share * stormSigma(k, gas.x);
    }
  }

  // The haze between the eye and here veils the light of all the dust and gas as it veils a surface
  float hazeT = spaceHazeThrough(t);
  light *= hazeT;
  iso *= hazeT;
  vec3 stormLight = stormSum * hazeT;
  vec4 media = vec4(light + stormLight, sigma);
  // The share of it alike in every direction (the storms glow alike every way)
  const vec3 luma = vec3(0.2126, 0.7152, 0.0722);
  float seen = dot(media.rgb, luma);
  float alike = seen > 1e-12 ? clamp(dot(iso + stormLight, luma) / seen, 0.0, 8.0) : 1.0;
  vec4 haze = vec4(sigmaHaze, sigmaHaze * vis * shade, sigmaHaze * spaceHazeFill(t) * open, alike);

  // Blended with the same place in the previous frame's grid
  if (kept) {
    media = mix(media, hm, eyeMove.w);
    haze = mix(haze, hh, eyeMove.w);
  }
  outColor = media;
  outHaze = haze;
}
