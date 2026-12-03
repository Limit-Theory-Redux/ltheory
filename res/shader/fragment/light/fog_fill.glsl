#include fragment
#include gamma
#include math
#include space_fog
#include lattice_noise
#include fog_grid
#include star_shadow

/* -- The space fog's media, per froxel ---------------------------------------------
   One texel of the froxel atlas (include/fog_grid) per froxel: what fills space at
   its centre, for light/fog_integrate to accumulate along the view rays.

   - the global haze: spaceFogDensity, thicker and thinner with the nebula's wisps
     (three octaves of 3D value noise in world space, so they stay put as the
     camera flies; the lattice offsets come from the CPU in double precision)
   - the local nebula and dust clouds (NebulaCloudSystem): soft ellipsoids cut by
     carving blobs and broken into filaments by warped noise, lit by the star
     (forward scattering, darker on their far side from it) and by the nebula
   - the ion storms (Modules/Weather): billowing lumps that glow in their own
     colour, pockets of charge in the lightning's, lit by the star on their
     sunward side (two probes toward it) and by their last strike
   - the dust of the rings and belts round the eye (AsteroidFieldSystem:
     dustFieldsNear), laid out like their rocks and lit past the star's
     shadow map, so the rocks, ships and stations carve light shafts into it;
     it thins out past the outermost cascade, so a far ring keeps its look

   Each frame samples a froxel at another depth in its slice (grid.z) and blends
   it with what the froxel held the frame before (reprojected: the same point
   in space, where the previous frame's grid had it), so over a few frames each
   froxel holds the media averaged along its slice: no banding between slices,
   and noise along the view rays (finer than the slices far away) averages out
   instead of flickering. Noise finer than a froxel across is replaced by its
   mean: the grid cannot show it.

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
    vec4 grid;            // xy froxels across the screen, z where in its slice each froxel is sampled (0..1)
    vec4 cellScale;       // world units per haze noise cell, per octave (x, y, z)
    vec4 cellBase[3];     // per octave: the integer cell the eye is in (xyz)
    vec4 eyeFrac[3];      // per octave: the eye's position inside that cell, in cells
    vec4 occluders[8];    // camera-relative centre, radius: the bodies that shadow the star
    int occluderCount;
    int blobCount;        // local nebula and dust clouds
    int stormCount;       // ion storms
    float blobScatter;    // share of the star's light the clouds' dust scatters
    float blobAmbient;    // share of the nebula's light it scatters
    float blobSelfShadow; // how dark its far side from the star gets
    float blobWisp;       // how much the noise breaks it into wisps (0..1)
    float stormSun;       // how much of the star's light the storms' lumps catch
    vec4 blobPos[16];     // camera-relative centre, w: signed density (< 0 carves)
    vec4 blobRadii[16];   // xyz radii, world units
    vec4 blobColor[16];   // the dust's tint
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

// How much of a noise octave of cell size `cell` a froxel `footprint` across can
// show: all of it when the froxel is a quarter of a cell, none from a cell up.
float octaveWeight(float footprint, float cell) {
  return 1.0 - smoothstep(0.25, 1.0, footprint / cell);
}

// --- The global haze -----------------------------------------------------------------
// Its density relative to spaceFogDensity at camera-relative p (mean 1).
float hazeMedium(vec3 p, float footprint) {
  float w0 = octaveWeight(footprint, cellScale.x);
  float w1 = octaveWeight(footprint, cellScale.y);
  float w2 = octaveWeight(footprint, cellScale.z);
  float n = 0.5 * (w0 > 0.0 ? mix(0.5, valueNoise3(ivec3(cellBase[0].xyz), eyeFrac[0].xyz + p / cellScale.x, 0x51a3u), w0) : 0.5)
          + 0.3 * (w1 > 0.0 ? mix(0.5, valueNoise3(ivec3(cellBase[1].xyz), eyeFrac[1].xyz + p / cellScale.y, 0x9e37u), w1) : 0.5)
          + 0.2 * (w2 > 0.0 ? mix(0.5, valueNoise3(ivec3(cellBase[2].xyz), eyeFrac[2].xyz + p / cellScale.z, 0x2c1bu), w2) : 0.5);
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

// One octave of value noise at 1/k of the haze's finest cell, its lattice kept
// exact round the eye (the CPU's double-precision cell, subdivided).
float wispOctave(vec3 p, float k, uint salt) {
  ivec3 base = ivec3(cellBase[2].xyz) * int(k) + ivec3(floor(eyeFrac[2].xyz * k));
  vec3 frac = fract(eyeFrac[2].xyz * k);
  return valueNoise3(base, frac + p * k / cellScale.z, salt);
}

// Wisps: three octaves (a quarter, a tenth and a twenty-fifth of the haze's
// finest cell), the finer ones warped by the coarse one, sharpened: the blobs'
// smooth shells break into filaments, lanes and knots.
float blobWisps(vec3 p, float footprint) {
  float cell = cellScale.z;
  float w1 = octaveWeight(footprint, cell / 4.0);
  if (w1 <= 0.0) return 1.0;
  float w2 = octaveWeight(footprint, cell / 10.0);
  float w3 = octaveWeight(footprint, cell / 25.0);
  float n1 = mix(0.5, wispOctave(p, 4.0, 0x7b1du), w1);
  vec3 warp = vec3(n1 - 0.5) * (cell * 0.08);
  float n2 = w2 > 0.0 ? mix(0.5, wispOctave(p + warp, 10.0, 0x91a7u), w2) : 0.5;
  float n3 = w3 > 0.0 ? mix(0.5, wispOctave(p + warp, 25.0, 0x3c5fu), w3) : 0.5;
  float n = 0.5 * n1 + 0.33 * n2 + 0.17 * n3;
  float w = smoothstep(0.3, 0.7, n);
  // Unbroken where the grid can't show the wisps (their mean is about 1)
  return mix(1.0, mix(1.0, 2.2 * w * w, blobWisp), w1);
}

// --- Ion storms ------------------------------------------------------------------------
// The cloud at q (the storm's own space: the unit sphere), 0..1: big lumps folded by finer
// ones, churning, thinning out to the edge, torn into wisps at the finest scale. `fine` is the
// froxel's size in the storm's radii: octaves finer than it give their mean.
float stormCloud(vec3 q, float seed, float fine) {
  float r2 = dot(q, q);
  if (r2 >= 1.0) return 0.0;
  vec3 drift = vec3(0.07, 0.03, -0.05) * time;
  vec3 w = q * 2.0 + drift + seed;
  w += 0.35 * vec3(valueNoise3(ivec3(0), q * 3.1 + seed, 0x1f2bu),
                   valueNoise3(ivec3(0), q * 3.1 + seed + 17.0, 0x5e61u),
                   valueNoise3(ivec3(0), q * 3.1 + seed + 31.0, 0x2d47u));
  float o3 = octaveWeight(fine, 1.0 / 14.6);
  float o4 = octaveWeight(fine, 1.0 / 38.0);
  float n = 0.5 * valueNoise3(ivec3(0), w, 0x7a11u)
          + 0.28 * valueNoise3(ivec3(0), w * 2.7 - drift, 0x3c5du)
          + 0.12 * (o3 > 0.0 ? mix(0.5, valueNoise3(ivec3(0), w * 7.3, 0x6b83u), o3) : 0.5)
          + 0.10 * (o4 > 0.0 ? mix(0.5, valueNoise3(ivec3(0), w * 19.0 + drift * 3.0, 0x4e2fu), o4) : 0.5);
  float body = 1.0 - r2;
  float d = smoothstep(0.34, 0.6, n * (0.55 + 0.6 * body) + 0.22 * body) * smoothstep(0.0, 0.25, body);
  // Wisps: the lumps' edges eaten away in streaks.
  float ow = octaveWeight(fine, 1.0 / 31.0);
  if (ow <= 0.0) return d * mix(1.0, 0.45, 0.6 * (1.0 - d));
  float wisp = mix(0.45, smoothstep(0.2, 0.7, valueNoise3(ivec3(0), w * vec3(31.0, 11.0, 31.0) + drift * 5.0, 0x51c3u)), ow);
  return d * mix(1.0, wisp, 0.6 * (1.0 - d));
}

// Pockets of charge through the storm, 0..1: where the cloud glows in the lightning's colour.
float stormCharge(vec3 q, float seed) {
  return smoothstep(0.55, 0.8, valueNoise3(ivec3(0), q * 1.6 + seed + vec3(0.0, 0.02, 0.0) * time, 0x2a97u));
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

  // The local clouds
  if (blobCount > 0) {
    float cut = -1.0; // what the carving blobs and the wisps leave here (once a blob is met)
    vec3 sunLight = vec3(-1.0);
    vec3 ambient = vec3(0.0);
    float c = dot(V, lightDir);
    const float g = 0.4;
    float phase = 0.7 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5) + 0.3;
    for (int i = 0; i < 16; i++) {
      if (i >= blobCount) break;
      float w = blobPos[i].w;
      if (w <= 0.0) continue;
      float prof = blobProfile(i, p);
      if (prof <= 1e-4) continue;
      if (cut < 0.0) {
        cut = blobCarve(p) * blobWisps(p, footprint);
        sunLight = lightColor * nebulaLightTint(lightDir, spaceLightTint);
        ambient = spaceFogColor(V);
      }
      float dens = spaceFogDensity * w * prof * cut;
      if (dens <= 0.0) continue;
      // Dust toward the star, through this blob (its mean profile is a half).
      // Light scattered many times inside the dust reaches deeper than the
      // direct beam: a third of it falls off four times slower.
      float tau = blobSelfShadow * spaceFogDensity * w * 0.5 * blobExit(i, p, lightDir);
      float tSun = mix(exp(-tau), exp(-0.25 * tau), 0.35);
      vec3 lit = sunLight * (blobScatter * phase * tSun * vis) + ambient * blobAmbient;
      light += dens * lit * blobColor[i].rgb;
      sigma += dens;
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
    float d = stormCloud(q, seed, fine);
    if (d <= 0.0) continue;
    float sigmaS = stormLook[k].x / (2.0 * R) * d; // so stormLook.x is the depth across the middle
    float flash = stormLook[k].z;
    vec3 sp = p - stormStrike[k].xyz;
    float reach = stormStrike[k].w;
    float lit = flash * exp(-dot(sp, sp) / (reach * reach));
    // Two probes toward the star: the lump's own shade, and the lumps beyond it.
    float sigmaR = stormLook[k].x / 2.0;
    // (Their shade is soft: the finest octaves and the wisps give their mean.)
    float probeFine = max(fine, 0.07);
    float nearD = stormCloud(q + lightDir * 0.06, seed, probeFine);
    float farD = stormCloud(q + lightDir * 0.25, seed, probeFine);
    float sun = exp(-sigmaR * (nearD * 0.06 + farD * 0.19)) * vis;
    // Thick lumps glow and catch the star; the thin gas between them stays dark.
    float charge = stormCharge(q, seed);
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
  if (eyeMove.w > 0.0) {
    vec4 q = vec4(V * mix(t0, t1, 0.5) + eyeMove.xyz, 1.0);
    vec4 clip = vec4(dot(prevViewProj[0], q), dot(prevViewProj[1], q), dot(prevViewProj[2], q), dot(prevViewProj[3], q));
    if (clip.w > 0.0) {
      vec2 at = clip.xy / clip.w * 0.5 + 0.5;
      float w = fogGridSliceOf(length(q.xyz)) - 0.5; // froxel centres
      if (all(greaterThanEqual(at, vec2(0.0))) && all(lessThanEqual(at, vec2(1.0))) && w >= -0.5 && w <= float(fogGridSlices) - 0.5) {
        float k0 = floor(clamp(w, 0.0, float(fogGridSlices) - 1.0));
        int k = int(k0);
        int k1 = min(k + 1, fogGridSlices - 1);
        float f = clamp(w - k0, 0.0, 1.0);
        vec2 a0 = fogGridAtlasUV(at, k, cells), a1 = fogGridAtlasUV(at, k1, cells);
        vec4 hm = mix(textureLod(historyMedia, a0, 0.0), textureLod(historyMedia, a1, 0.0), f);
        vec4 hh = mix(textureLod(historyHaze, a0, 0.0), textureLod(historyHaze, a1, 0.0), f);
        // A history that isn't a number (NaN fails x == x) is dropped: blended in, it would stay forever.
        if (!all(equal(hm, hm)) || !all(equal(hh, hh))) { hm = media; hh = haze; }
        media = mix(media, hm, eyeMove.w);
        haze = mix(haze, hh, eyeMove.w);
      }
    }
  }
  outColor = media;
  outHaze = haze;
}
