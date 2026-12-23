#include fragment
#include gamma
#include math
#include space_fog
#include fog_grid

/* -- The clouds' and the storms' detail, per pixel ----------------------------------
   The froxel grid holds the dust clouds, the blobs and the ion storms as soft as a
   froxel. This pass marches the clouds and blobs along each pixel's ray (at the fog
   quality's detail resolution, or sparsely: one pixel of each 2x2 of it a frame, a
   different one each frame, light/fog_detail_resolve filling in the rest; `steps`
   through the span they cover, up to the surface, placed where they hold the most:
   guideSteps), and each storm through its sphere alike, twice over: with their
   noise at the pixel's size and at the froxel's, under the same light. The
   difference is the detail the grid can't hold: the threads, the filaments, the
   sharp rims, the dark lanes, the storms' wisps and lump edges.
   The pixel's march also dims a cloud's light on its way to the eye colour by
   colour (dust stops blue light more than red), where the grid has one extinction
   for all; and past the grid's far end, which holds nothing, it is the whole cloud.
   light/fog_detail_resolve averages it over the frames, and the lighting
   composite adds it to what the grid gives (light/composite).
   Whatever stands in the fog in front of the nebula (a storm) hides the detail
   as it hides the nebula: it is dimmed by how much less the grid lets through to
   where the ray enters the nebula than the haze alone would. A storm's detail is
   dimmed by all the grid holds in front of it, the haze too (as the grid veils
   the storm itself).

   It also hands the composite the backdrop's terms from the grid's sky atlas, so
   the composite needs one texture for both:

   outColor, a surface: rgb the light the detail adds (or takes away), a what the
             detail lets through against the grid's nebulae (a ratio)
   outColor, the backdrop: rgb the same, less the nebula's colour the haze added
             (the backdrop is the nebula itself); a times what all but the haze
             let through
   outDist:  r how far along the ray the detail lies (its light's mean), for
             light/fog_detail_resolve to find it in the frame before
----------------------------------------------------------------------------- */

layout(location = 1) out vec4 outDist;

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;        // toward the star
    int steps;            // samples through the clouds' and blobs' span (the fog quality's, up to 32; 0: none)
    vec3 lightColor;
    int blobCount;
    vec4 grid;            // xy froxels across the screen (the sky atlas's tiles), z the frame
                          // (0..63: where along each step it marches), w this pass's pixels down
    vec4 nebulaOrigin;    // xyz the eye in the nebulae's large forms (cells), w world units per cell
    vec4 nebulaDetail;    // xyz the eye in their fine filaments (cells), w world units per cell
    vec4 nebulaLook;      // x the gas's glow, y its opacity, z the dust's opacity, w how much dust
    vec4 occluders[8];    // camera-relative centre, radius: the bodies that shadow the star
    int occluderCount;
    float blobScatter;
    float blobAmbient;
    float blobSelfShadow;
    float blobWisp;
    float time;           // seconds (wrapped): the storms' churn
    int stormCount;       // ion storms
    float stormSun;       // how much of the star's light the storms' lumps catch
    vec4 blobPos[16];     // camera-relative centre, w: signed density (< 0 carves)
    vec4 blobRadii[16];   // xyz radii, world units
    vec4 blobColor[16];   // the gas's glow shielded from the star (deep), w 1 where it is dust
    vec4 blobGlow[16];    // its glow in the star's full light (hot)
    vec4 storms[4];       // camera-relative centre, radius
    vec4 stormLook[4];    // x optical depth across the middle, y seed, z the flash (0..1)
    vec4 stormStrike[4];  // camera-relative point of the last strike, w the flash's reach
    vec4 stormTint;       // rgb the storms' own glow
    vec4 lightningColor;  // rgb
    vec4 sparse;          // xy where in its 2x2 output pixels this pixel marches this frame (in
                          // its own pixels, from its centre), z 1 marching sparsely (else xy 0)
    vec4 bandOrigin[4];   // the rings' and belts' bands: camera-relative origin, w the band's mid radius
    vec4 bandAxis[4];     // the plane's normal, w half the band's width
    vec4 bandLook[4];     // x the dust's extinction where densest, y 1 where the froxel grid holds
                          // this field's dust round the eye (light/fog_fill), z the share of the
                          // star's light its dust scatters, w its spread across its plane (sigma)
    int bandCount;
    int bandSteps;        // samples through each band's slab
    float bandReach;      // where the grid's dust round the eye thins out: 0.8..1.5 x this
    float bandAmbient;    // share of the nebula's light the bands' dust scatters
    float bandPhaseMax;   // the most its forward lobe brightens it toward the star (x its mean)
    float bandMaxDepth;   // the most a band hides along any ray
    // The dust clouds (include/dust_cloud)
    vec4 dustPos[4];
    vec4 dustX[4];
    vec4 dustY[4];
    vec4 dustZ[4];
    vec4 dustSun[4];
    vec4 dustSeed[4];
    vec4 dustLook[4];
    int dustCount;
};

#group 3
uniform sampler2D texDepth;   // linear depth
uniform sampler2D texSky;     // light/fog_integrate's outSky
uniform sampler3D fogNoise;   // fragment/gen/fog_noise
uniform sampler3D dustDensity;    // fragment/gen/dust_cloud
uniform sampler3D dustLight;      // fragment/gen/dust_cloud_light

#include nebula
#include dust_cloud
#include storm
#include fog
#include field_band

// Where the ray from the eye along V is inside the clouds' boxes and the blobs: (enter,
// leave), enter > leave where it misses them all.
vec2 mediaSpan(vec3 V) {
  vec2 span = vec2(1e30, -1e30);
  for (int k = 0; k < 4; k++) {
    if (k >= dustCount) break;
    vec3 h = vec3(dustX[k].w, dustY[k].w, dustZ[k].w);
    vec3 o = dustLocal(k, vec3(0.0));
    vec3 d = vec3(dot(V, dustX[k].xyz), dot(V, dustY[k].xyz), dot(V, dustZ[k].xyz));
    // An axis the ray runs across: never parallel to a side
    d = mix(d, vec3(1e-6), lessThan(abs(d), vec3(1e-6)));
    vec3 a = (-h - o) / d, b = (h - o) / d;
    vec3 lo = min(a, b), hi = max(a, b);
    float enter = max(lo.x, max(lo.y, lo.z)), leave = min(hi.x, min(hi.y, hi.z));
    if (leave <= max(enter, 0.0)) continue;
    span = vec2(min(span.x, enter * dustPos[k].w), max(span.y, leave * dustPos[k].w));
  }
  for (int i = 0; i < 16; i++) {
    if (i >= blobCount) break;
    if (blobPos[i].w <= 0.0) continue;
    vec3 r = blobRadii[i].xyz;
    vec3 oo = -blobPos[i].xyz / r;
    vec3 dd = V / r;
    float a = dot(dd, dd), b = dot(oo, dd), c = dot(oo, oo) - 1.0;
    float disc = b * b - a * c;
    if (disc <= 0.0) continue;
    float s = sqrt(disc);
    span = vec2(min(span.x, (-b - s) / a), max(span.y, (-b + s) / a));
  }
  return span;
}

// Where step k of n lies along a span `len` long that starts at the eye (`fromEye`)
// or ahead of it, `jitter` (0..1) along the step: its distance from the span's start
// and its length. From the eye the steps lengthen with the square of their count, so
// the near part, which spans the most pixels, is marched finest.
vec2 spanStep(int k, int n, float len, float jitter, bool fromEye) {
  float x = (float(k) + jitter) / float(n);
  if (!fromEye) return vec2(x * len, len / float(n));
  return vec2(x * x * len, len * float(2 * k + 1) / float(n * n));
}

/* -- Where the steps go ------------------------------------------------------------
   The span through the clouds is mostly thin or empty: between them, in their hollows,
   in their faint outskirts. Spread evenly, most steps land there and the threads
   between them are missed. So the span is cut into GUIDE pieces (as spanStep cuts
   it), what each holds is read once at its middle, coarsely (mediaEnvelope), and the
   steps are placed by it: each piece gets steps in proportion to what it holds times
   its length (a little for an empty one, so nothing is skipped outright), and near
   the eye more, as a pixel there covers more of the cloud. Each step's length is what
   it stands for, so the march adds up as an even one would. */
const int GUIDE = 16;
float guideEnd[GUIDE + 1];   // where each piece ends, from the span's start
float guideCdf[GUIDE + 1];   // the steps' share up to the end of each piece (0..1)

// How much the clouds and blobs hold at camera-relative p, over `across`: their extinction,
// about (the blobs' without their noise, the clouds' at a coarse level).
float mediaEnvelope(vec3 p, float across) {
  float e = blobCount > 0 ? spaceFogDensity * nebulaEnvelope(p) : 0.0;
  for (int k = 0; k < 4; k++) {
    if (k >= dustCount) break;
    e += dustBaked(k, dustLocal(k, p), across / dustPos[k].w) * dustDepth(k) / dustPos[k].w;
  }
  return e;
}

// Reads the envelope along the span from t0, `len` long, and sets the pieces' shares.
void guideSteps(vec3 V, float t0, float len, bool fromEye) {
  guideEnd[0] = 0.0;
  guideCdf[0] = 0.0;
  float total = 0.0;
  float w[GUIDE];
  float peak = 0.0;
  for (int i = 0; i < GUIDE; i++) {
    vec2 st = spanStep(i, GUIDE, len, 0.5, fromEye);
    guideEnd[i + 1] = spanStep(i + 1, GUIDE, len, 0.0, fromEye).x;
    float e = mediaEnvelope(V * (t0 + st.x), st.y);
    peak = max(peak, e);
    // Near the eye a piece spans more pixels: its steps count for more there
    float near = fromEye ? 1.0 / (1.0 + 4.0 * st.x / len) : 1.0;
    w[i] = e * st.y * near;
  }
  // An empty piece keeps a twentieth of an even share
  float floorShare = 0.05 * peak * len / float(GUIDE);
  for (int i = 0; i < GUIDE; i++) {
    total += w[i] + floorShare;
    guideCdf[i + 1] = total;
  }
  for (int i = 1; i <= GUIDE; i++) guideCdf[i] /= max(total, 1e-30);
}

// Step k of n placed by guideSteps, `jitter` (0..1) along it: its distance from the
// span's start and the length it stands for.
vec2 guidedStep(int k, int n, float jitter) {
  float u = (float(k) + jitter) / float(n);
  int j = 0;
  for (int i = 0; i < GUIDE - 1; i++) {
    if (guideCdf[i + 1] <= u) j = i + 1;
  }
  float c0 = guideCdf[j], c1 = guideCdf[j + 1];
  float a = guideEnd[j], b = guideEnd[j + 1];
  float share = max(c1 - c0, 1e-6);
  float t = a + (b - a) * clamp((u - c0) / share, 0.0, 1.0);
  // The piece's length over the steps it gets
  return vec2(t, (b - a) / (share * float(n)));
}

// Where the ray from the eye along V is inside storm k's sphere (as blobSpan)
vec2 stormSpan(int k, vec3 V) {
  vec3 c = storms[k].xyz;
  float R = storms[k].w;
  float b = dot(c, V);
  float disc = b * b - dot(c, c) + R * R;
  if (disc <= 0.0) return vec2(1e30, -1e30);
  float s = sqrt(disc);
  return vec2(b - s, b + s);
}

// Where the ray from the eye along V can meet band i's dust: inside the sphere round
// the band and within three sigmas of its plane (include/field_band); enter > leave
// where it misses.
vec2 bandSpan(int i, vec3 V) {
  vec3 o = bandOrigin[i].xyz;
  vec3 n = bandAxis[i].xyz;
  float R = bandOrigin[i].w + bandAxis[i].w;
  float b = dot(o, V);
  float disc = b * b - dot(o, o) + R * R;
  if (disc <= 0.0) return vec2(1e30, -1e30);
  float s = sqrt(disc);
  vec2 span = vec2(b - s, b + s);
  float H = 3.0 * bandLook[i].w;
  float h0 = -dot(o, n); // the eye's height over the plane
  float c = dot(V, n);
  if (abs(c) < 1e-7) return abs(h0) < H ? span : vec2(1e30, -1e30);
  float ta = (-H - h0) / c, tb = (H - h0) / c;
  return vec2(max(span.x, min(ta, tb)), min(span.y, max(ta, tb)));
}

void main() {
  // The ray marched: the pixel's own, or sparsely the one through the output pixel
  // it marches this frame (both interpolate linearly across the screen)
  vec2 at = uv + dFdx(uv) * sparse.x + dFdy(uv) * sparse.y;
  vec3 V = normalize(worldDir + dFdx(worldDir) * sparse.x + dFdy(worldDir) * sparse.y);
  ivec2 dsize = textureSize(texDepth, 0);
  float depth = texelFetch(texDepth, fogDepthPixel(at, dsize), 0).x;
  bool backdrop = depth <= 0.0 || depth >= 0.5 * farPlane;

  vec3 dS = vec3(0.0);
  float ratio = 1.0;
  const int MAX_STEPS = 32;
  const int STORM_STEPS = 8;
  // Each output pixel's own offset along the steps (interleaved gradient noise), its
  // pattern shifted each frame so that neighbours and frames both cover the step:
  // light/fog_detail_resolve averages the frames
  vec2 pixelAt = sparse.z > 0.0 ? 2.0 * (gl_FragCoord.xy + sparse.xy) : gl_FragCoord.xy;
  vec2 ign = pixelAt + 5.588238 * grid.z;
  float jitter = fract(52.9829189 * fract(dot(ign, vec2(0.06711056, 0.00583715))));
  // Where the detail lies, weighted by the light it sends (for the resolve's reprojection)
  float wSum = 0.0, wtSum = 0.0;
  // A pixel and a froxel, across, per unit of distance
  float pixel = 2.0 / (grid.w * mProj[1][1]);
  float froxel = 2.0 / (grid.y * mProj[1][1]);
  if ((blobCount > 0 || dustCount > 0) && steps > 0) {
    vec2 span = mediaSpan(V);
    float t0 = max(span.x, 0.0);
    float t1 = backdrop ? span.y : min(span.y, depth);
    if (t1 > t0) {
      bool fromEye = span.x <= 0.0;
      guideSteps(V, t0, t1 - t0, fromEye);
      vec3 sunLight = lightColor * nebulaLightTint(lightDir, spaceLightTint);
      vec3 skyLight = spaceFogColor(V);
      vec3 Sf = vec3(0.0), Sc = vec3(0.0), Tf = vec3(1.0);
      float Tc = 1.0;
      for (int k = 0; k < MAX_STEPS; k++) {
        if (k >= steps || max(Tf.r, Tc) < 0.01) break;
        vec2 st = guidedStep(k, steps, jitter);
        float t = t0 + st.x, dt = st.y;
        vec3 p = V * t;
        // The same point twice: at the pixel's size and at the froxel's, under the same
        // shade toward the star
        vec3 lf = vec3(0.0), lc = vec3(0.0), sf = vec3(0.0);
        float sc = 0.0;
        float vis = -1.0;
        for (int c = 0; c < 4; c++) {
          if (c >= dustCount) break;
          float unit = dustPos[c].w;
          vec3 u = dustLocal(c, p);
          float base = dustBaked(c, u, t * pixel / unit);
          float coarse = dustBaked(c, u, t * froxel / unit);
          if (max(base, coarse) <= 1e-4) continue;
          if (vis < 0.0) vis = bodyShadow(p);
          float fine = base * dustFine(c, u, t * pixel / unit);
          vec3 even;
          vec3 glow = dustGlow(c, u, base, V, sunLight * vis, skyLight, even);
          float s = dustDepth(c) / unit;
          lf += s * fine * dustStops * glow;
          sf += s * fine * dustStops;
          lc += s * coarse * glow;
          sc += s * coarse;
        }
        float env, tSun;
        vec4 deep;
        vec3 hot;
        if (blobCount > 0 && nebulaBlobs(p, env, tSun, deep, hot)) {
          if (vis < 0.0) vis = bodyShadow(p);
          float probe = nebulaGas(p + lightDir * nebulaDetail.w * 0.6, env, t * froxel).x;
          vec3 l;
          float s;
          nebulaShade(V, nebulaGas(p, env, t * pixel), probe, tSun, vis, deep, hot, l, s);
          lf += l;
          sf += vec3(s);
          nebulaShade(V, nebulaGas(p, env, t * froxel), probe, tSun, vis, deep, hot, l, s);
          lc += l;
          sc += s;
        }
        if (vis < 0.0) continue;
        // Past its far end the grid holds nothing: all of it is this march's
        bool past = t > fogGridFar;
        if (past) {
          lc = vec3(0.0);
          sc = 0.0;
        }
        vec3 af = exp(-sf * dt);
        float ac = exp(-sc * dt);
        Sf += Tf * lf * mix((1.0 - af) / max(sf, vec3(1e-12)), vec3(dt), lessThan(sf, vec3(1e-9)));
        Sc += Tc * lc * (sc > 1e-9 ? (1.0 - ac) / sc : dt);
        float w = dot(past ? Tf * lf : Tc * lc, vec3(1.0)) * dt + 1e-30;
        wSum += w;
        wtSum += w * t;
        Tf *= af;
        Tc *= ac;
      }
      // What stands in front of the clouds hides their detail
      float hazeT = max(exp(-spaceFogDensity * t0), 1.0 - spaceFogMax);
      float front = clamp(fogAt(at, t0).a / hazeT, 0.0, 1.0);
      dS = (Sf - Sc) * front;
      ratio = mix(1.0, clamp(Tf.g / max(Tc, 1e-3), 0.0, 4.0), front);
    }
  }

  // The storms, each through its own sphere. Past the grid's far end the grid
  // holds none of a storm, so there the march is all of it, not a difference: a
  // storm far off or larger than the grid still shows (at a quality without
  // detail steps, that part alone is marched)
  for (int k = 0; k < 4; k++) {
    if (k >= stormCount) break;
    vec2 span = stormSpan(k, V);
    float t0 = max(span.x, 0.0);
    float t1 = backdrop ? span.y : min(span.y, depth);
    // As many steps as before the nebulae's were placed by their envelope (STORM_STEPS): a
    // storm's sphere is filled throughout
    int n = min(steps, STORM_STEPS);
    if (n <= 0) {
      t0 = max(t0, fogGridFar);
      n = 4;
    }
    if (t1 <= t0) continue;
    float R = storms[k].w;
    float pockets = stormPockets(k);
    bool fromEye = span.x <= 0.0 && t0 == 0.0;
    vec3 Sf = vec3(0.0), Sc = vec3(0.0);
    float Tf = 1.0, Tc = 1.0;
    for (int i = 0; i < MAX_STEPS; i++) {
      if (i >= n || max(Tf, Tc) < 0.01) break;
      vec2 st = spanStep(i, n, t1 - t0, jitter, fromEye);
      float t = t0 + st.x, dt = st.y;
      vec3 p = V * t;
      // The same point twice: its cloud at the pixel's size and at the froxel's,
      // under the same shade
      vec3 q = (p - storms[k].xyz) / R;
      float df = stormCloud(q, stormLook[k].y, t * pixel / R, true, pockets);
      float dc = stormCloud(q, stormLook[k].y, t * froxel / R, true, pockets);
      if (max(df, dc) <= 0.0) continue;
      vec3 shade = stormShade(k, q, t * froxel / R, bodyShadow(p));
      vec3 lf, lc;
      float sf, sc;
      stormLight(k, p, df, shade, lf, sf);
      stormLight(k, p, dc, shade, lc, sc);
      bool past = t > fogGridFar;
      if (past) {
        lc = vec3(0.0);
        sc = 0.0;
      }
      float af = exp(-sf * dt), ac = exp(-sc * dt);
      Sf += Tf * lf * (sf > 1e-9 ? (1.0 - af) / sf : dt);
      Sc += Tc * lc * (sc > 1e-9 ? (1.0 - ac) / sc : dt);
      float w = (past ? Tf * dot(lf, vec3(1.0)) : Tc * dot(lc, vec3(1.0))) * dt + 1e-30;
      wSum += w;
      wtSum += w * t;
      Tf *= af;
      Tc *= ac;
    }
    float front = clamp(fogAt(at, t0).a, 0.0, 1.0);
    dS += (Sf - Sc) * front;
    ratio *= mix(1.0, clamp(Tf / max(Tc, 1e-3), 0.0, 4.0), front);
  }

  // The rings' and belts' dust from afar: each band through the slab where it lies, at
  // its own thin extinction, lit as the grid lights the dust round the eye. Where the
  // grid holds a field's dust (round the eye, thinning out from 0.8 to 1.5 x bandReach)
  // the band takes over as the grid's thins out.
  for (int i = 0; i < 4; i++) {
    if (i >= bandCount) break;
    vec2 span = bandSpan(i, V);
    bool nearGrid = bandLook[i].y > 0.0;
    float t0 = max(span.x, nearGrid ? 0.8 * bandReach : 0.0);
    float t1 = backdrop ? span.y : min(span.y, depth);
    if (t1 <= t0) continue;
    // The grid's dust's milder forward lobe (Henyey-Greenstein, mean 1)
    const float g = 0.3;
    float phase = min((1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * dot(V, lightDir), 1.5), bandPhaseMax);
    vec3 sun = lightColor * nebulaLightTint(lightDir, spaceLightTint) * (0.25 * phase * bandLook[i].z);
    vec3 ambient = spaceFogColor(V) * bandAmbient;
    vec3 S = vec3(0.0);
    float tau = 0.0;
    int n = min(bandSteps, MAX_STEPS);
    for (int k = 0; k < MAX_STEPS; k++) {
      if (k >= n) break;
      vec2 st = spanStep(k, n, t1 - t0, jitter, false);
      float t = t0 + st.x;
      vec3 p = V * t;
      float dens = bandLook[i].x * fieldBand(p - bandOrigin[i].xyz, bandAxis[i].xyz, bandOrigin[i].w, bandAxis[i].w,
                                             bandLook[i].w);
      if (nearGrid) dens *= smoothstep(0.8 * bandReach, 1.5 * bandReach, t);
      if (dens <= 0.0) continue;
      float a = dens * st.y;
      vec3 l = exp(-tau) * (sun * bodyShadow(p) + ambient) * (1.0 - exp(-a));
      S += l;
      tau += a;
      float w = dot(l, vec3(1.0)) + 1e-30;
      wSum += w;
      wtSum += w * t;
    }
    if (tau <= 0.0) continue;
    // At most bandMaxDepth along any ray: edge-on a glowing line, not a wall
    if (tau > bandMaxDepth) S *= (1.0 - exp(-bandMaxDepth)) / (1.0 - exp(-tau));
    float front = clamp(fogAt(at, t0).a, 0.0, 1.0);
    dS += S * front;
    ratio *= exp(-min(tau, bandMaxDepth));
  }

  if (backdrop) {
    // The grid's last slice at this pixel: the haze's share of the nebula's colour,
    // and what all but the haze let through
    vec2 cells = grid.xy;
    vec2 sky = textureLod(texSky, fogGridAtlasUV(at, fogGridSlices - 1, cells), 0.0).xy;
    dS -= spaceFogColor(V) * sky.x;
    ratio *= sky.y;
  }
  outColor = vec4(dS, ratio);
  // No detail: where the surface is, or the backdrop (far enough to move only as the view turns)
  outDist = vec4(wSum > 0.0 ? wtSum / wSum : (backdrop ? 1e7 : depth), 0.0, 0.0, 0.0);
}
