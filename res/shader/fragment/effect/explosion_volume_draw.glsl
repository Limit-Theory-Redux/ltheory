#include fragment
#include math
#include noise
#include draw_block
#include scene_depth

// Multi-stage volumetric ship-death explosion:
//   1. Blinding white-blue/gold reactor ignition core flash (bloom-catching HDR)
//   2. Ragged, asymmetric volumetric fireball with directional breach jets,
//      carved turbulent voids, incandescent plasma cracks, and cooling embers
//      (strictly non-spherical: no uniform density floor)
//   3. 3D tilted expanding plasma shockwave ring (analytical ray-plane hit)
//   4. Ballistic hull fragments: tumbling hot chunks and fine cooling sparks
//
// All fields are pure trig/value-noise => deterministic across GPUs.
//
// Draw-block contract shared with the vertex stage
// (vertex/billboard/explosion_draw.glsl, quad half-extent = size * 2.45):
// drawUser[0] = (age, seed, life, -), drawUser[1] = (origin.xyz, size),
// drawUser[2] = (up.xyz, steps); origin is camera-relative. steps: how many
// march steps, by its size on screen (0: MAX_STEPS).

#define age (drawUser[0].x)
#define seed (drawUser[0].y)
#define life (drawUser[0].z)
#define origin (drawUser[1].xyz)
#define size (drawUser[1].w)
#define up (drawUser[2].xyz)
#define stepCount (drawUser[2].w)

const float animSpeed = 0.55;
const int   MAX_STEPS = 42;

// Deterministic hash -> vec3 in [-1, 1]
vec3 hash31(float p) {
  vec3 p3 = fract(vec3(p) * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.xxy + p3.yzz) * p3.zyx) * 2.0 - 1.0;
}

// Rotating-wave turbulence: successive |sin+cos| bands at rising frequency,
// domain rotated/permuted between octaves. Deterministic (pure trig).
float churn(vec3 p, float ph) {
  float n = 0.0;
  float amp = 0.62;
  float f = 2.1;
  for (int i = 0; i < 4; i++) {
    n += amp * abs(sin(p.y * f + ph) + cos(p.x * f - ph * 0.61));
    p.xz = mat2(-0.7374, 0.6755, -0.6755, -0.7374) * p.xz;
    p.xy = p.yx;
    f *= 1.94;
    amp *= 0.52;
  }
  return n;
}

// Per-instance domain rotation: two seed-derived plane rotations make the
// macro lobe structure unique per explosion.
vec3 seedWarp(vec3 p, float sd) {
  float a1 = fract(sd * 0.113) * 6.2832;
  float a2 = fract(sd * 0.271) * 6.2832;
  p.xy = mat2(cos(a1), -sin(a1), sin(a1), cos(a1)) * p.xy;
  p.yz = mat2(cos(a2), -sin(a2), sin(a2), cos(a2)) * p.yz;
  return p;
}

// Asymmetric volumetric fire density in normalized local space.
// No uniform spherical floor: erosion carves genuine voids and directional
// breach jets stretch the silhouette into jagged, violent plumes.
float fireDensity(vec3 lp, float R, float u, float t, float ph, float sd,
                  vec3 jet0, vec3 jet1, vec3 jet2,
                  out float oHeat, out float oSpark) {
  float r = length(lp);
  vec3 dir = lp / max(r, 1e-4);
  vec3 sp = seedWarp(lp, sd);
  vec3 sdir = seedWarp(dir, sd);

  float lobeFq = 2.1 + 1.2 * fract(sd * 0.173);
  float lobeBq = 2.9 + 1.4 * fract(sd * 0.291);
  float adv    = 2.1 + 1.0 * fract(sd * 0.359);

  // Radially advected turbulence: plasma streams violently outward.
  vec3 fq = sp * 3.1 - sdir * (t * adv);
  float turb = 0.48 * churn(fq, ph)
             + 0.32 * churn(sp * 6.2 + 31.7, ph * 1.41 + 11.0)
             + 0.20 * fSmoothNoise(lp * (5.0 + 4.5 * R) + sd * 0.77
                                   - dir * ph * 0.45, 2, 2.05);

  // 3 directional hull-breach jets erupting asymmetrically from the core
  float j0 = pow(max(0.0, dot(dir, jet0)), 5.0);
  float j1 = pow(max(0.0, dot(dir, jet1)), 6.0);
  float j2 = pow(max(0.0, dot(dir, jet2)), 5.5);
  float jets = (j0 * 0.58 + j1 * 0.48 + j2 * 0.42) * smoothstep(0.02, 0.25, u);

  // Strong macro lobing so the outer contour is deeply irregular & jagged.
  float lobeAmp = 0.44 * (1.0 - 0.30 * smoothstep(0.85, 1.35, R));
  float lobeF = churn(sdir * lobeFq + sd, ph * 0.75);
  float lobeB = churn(sdir * lobeBq - sd, ph * 0.62 + 40.0);

  float Ro = R * (0.86 + lobeAmp * (lobeF - 0.85) + jets);
  float Ri = R * (0.36 + 0.34 * (lobeB - 0.55)) * smoothstep(0.10, 0.78, u);

  float wOut = smoothstep(Ro + 0.14, Ro - 0.12, r);
  float wIn  = smoothstep(Ri - 0.08, Ri + 0.18, r);
  float shell = wOut * wIn;

  // Radial plasma filaments: stretched along radius for violent flame tongues.
  float fil = fSmoothNoise(vec3(r * (8.5 + 3.5 * R), sp.y * 2.4, sp.z * 2.4)
                           + ph * 0.28, 2, 2.15);
  float d = shell * (0.28 + 1.15 * fil);

  // Deep silhouette notches tear the outer edge apart.
  float notch = fSmoothNoise(sdir * 5.8 + sd * 0.41 - dir * t * 0.6, 2, 2.0);
  d *= 1.0 - 0.55 * smoothstep(0.42, 0.92, r / max(Ro, 0.25))
             * smoothstep(0.38, 0.72, notch);

  // Fast outrunning micro-embers embedded in the volume
  float sparkN = fSmoothNoise(sp * 14.0 - sdir * (t * adv * 2.4) + sd, 2, 2.2);
  oSpark = smoothstep(0.75, 0.93, sparkN)
         * smoothstep(Ro + 0.35, Ro - 0.05, r)
         * (1.0 - smoothstep(0.35, 0.95, u));

  // Progressive turbulent erosion: genuinely carves open dark gaps and breaks
  // the shell into isolated glowing wisps rather than a solid ball.
  float carve = mix(0.42, 1.12, smoothstep(0.08, 0.92, u))
              + 0.10 * (fract(sd * 0.317) - 0.5);
  float erosion = smoothstep(carve - 0.22, carve + 0.18, turb + 0.28 * fil + jets * 0.35);
  d *= erosion;

  // Hot filamentary lattice: narrow cracks burn incandescent while thick outer
  // billows cool to deep ember red.
  float cells = smoothstep(0.48, 0.80, 0.55 * turb + 0.45 * fil);
  d *= mix(0.45, 1.35, cells);

  // Reactor ignition core flash (first ~20% of life)
  float coreFlash = exp(-r * r * 26.0) * (1.0 - smoothstep(0.02, 0.22, u));
  d += coreFlash * 1.6;

  // Local heat drives the blackbody color ramp (cracks + jets + core are hotter)
  oHeat = clamp((1.05 - 0.62 * (r / max(Ro, 0.35))) * (0.45 + 0.85 * cells)
                + coreFlash * 0.95 + jets * 0.28 - 0.42 * smoothstep(0.35, 0.95, u),
                0.0, 1.15);

  // Clean finite support strictly inside BOUND (2.25)
  d *= 1.0 - smoothstep(1.55, 1.98, r);
  return max(d, 0.0);
}

// Analytical 3D tilted expanding plasma shockwave ring (single ray-plane hit).
vec3 evalShockwaveRing(vec3 roLocal, vec3 rd, float u, float ph, float sd, float maxTLocal) {
  float ringEnv = smoothstep(0.0, 0.04, u) * (1.0 - smoothstep(0.36, 0.78, u));
  if (ringEnv <= 0.001) {
    return vec3(0.0);
  }

  // Seed-derived 3D plane normal (tilted relative to camera for dramatic depth)
  vec3 n = normalize(hash31(sd * 1.37 + 7.1) + vec3(0.0, 0.35, 0.0));
  float denom = dot(rd, n);
  if (abs(denom) < 1e-3) {
    return vec3(0.0);
  }
  float tHit = -dot(roLocal, n) / denom;
  if (tHit <= 0.0 || tHit >= maxTLocal) {
    return vec3(0.0);
  }

  vec3 pHit = roLocal + rd * tHit;
  float r = length(pHit);
  if (r > 2.20) {
    return vec3(0.0);
  }

  // Fast expanding shockwave radius
  float ringR = 0.12 + 1.82 * (1.0 - exp(-3.5 * u));
  float dr = r - ringR;

  // Build orthonormal basis in the ring plane for azimuthal plasma variation
  vec3 refV = abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
  vec3 b1 = normalize(cross(n, refV));
  vec3 b2 = cross(n, b1);
  float ang = atan(dot(pHit, b2), dot(pHit, b1));

  // Turbulent breakup along the ring circumference so it reads as ionized plasma
  float azNoise = 0.55 + 0.45 * sin(ang * 5.0 + sd) * cos(ang * 9.0 - ph * 1.4)
                + 0.35 * fSmoothNoise(pHit * 3.8 + sd * 0.3, 2, 2.0);
  azNoise = clamp(azNoise, 0.25, 1.35);

  // Crisp, thin ionized leading shock edge + delicate plasma wake
  float widthFront = 0.018 + 0.032 * u;
  float widthTrail = 0.065 + 0.12 * u;
  float band = dr >= 0.0
    ? exp(-(dr * dr) / (widthFront * widthFront))
    : exp(-(dr * dr) / (widthTrail * widthTrail)) * 0.50;

  // Keep edge-on views crisp without blowing out
  float grazing = mix(0.55, 1.10, 1.0 - abs(denom));
  float radialFade = 1.0 - smoothstep(1.65, 2.15, r);
  float intensity = band * azNoise * ringEnv * radialFade * grazing;

  // Electric cyan-white shock front cooling into subtle amber plasma skirt
  vec3 frontCol = mix(vec3(0.55, 0.86, 1.0), vec3(1.0, 0.68, 0.32), smoothstep(0.18, 0.65, u));
  vec3 trailCol = vec3(0.95, 0.32, 0.06);
  vec3 ringCol = mix(trailCol, frontCol, smoothstep(-0.05, 0.015, dr));

  return ringCol * intensity * 0.85;
}

// Ballistic hull fragments flung from the blast: a few big tumbling chunks
// (a hot, flickering head with a short smoke-dark ember wake) and many fine
// sparks (thin bright streaks that cool from white to red as they slow).
// Each is the closest approach of the eye ray to a short segment; `pix` is
// the angular size of a pixel, and no streak is drawn thinner than a pixel
// (with its glow scaled down to match), so a thin one does not crawl and
// break up into stepped lines as it moves.
const int CHUNKS = 7;
const int SPARKS = 26;

float fragmentGlow(vec3 roLocal, vec3 rd, vec3 pTail, vec3 pHead, float width,
                   float pix, float maxTLocal, out float vSeg, out float headD2, out float headS) {
  vec3 seg = pHead - pTail;
  float c = max(dot(seg, seg), 1e-6);
  vec3 w0 = roLocal - pTail;
  float b = dot(rd, seg);
  float d = dot(rd, w0);
  float e = dot(seg, w0);
  float denom = max(c - b * b, 1e-6);
  vSeg = clamp((e - b * d) / denom, 0.0, 1.0);
  float sRay = max(0.0, b * vSeg - d);
  headS = max(0.0, dot(pHead - roLocal, rd));
  vec3 hd = roLocal + rd * headS - pHead;
  headD2 = dot(hd, hd);
  if (sRay >= maxTLocal) {
    return 0.0;
  }
  vec3 diff = (roLocal + rd * sRay) - (pTail + seg * vSeg);
  float d2 = dot(diff, diff);
  // Never thinner than a pixel at that distance; keep the energy the same
  float wPix = max(width, pix * max(sRay, 1e-3));
  return exp(-d2 / (wPix * wPix)) * (width / wPix);
}

vec3 evalDebrisStreaks(vec3 roLocal, vec3 rd, float u, float sd, float tAge, float pix, float maxTLocal) {
  float debEnv = smoothstep(0.005, 0.04, u) * (1.0 - smoothstep(0.55, 0.98, u));
  if (debEnv <= 0.001) {
    return vec3(0.0);
  }
  vec3 total = vec3(0.0);

  for (int i = 0; i < CHUNKS; i++) {
    float fi = float(i);
    vec3 h = hash31(sd * 2.13 + fi * 19.37 + 3.1);
    vec3 dir = normalize(h + vec3(1e-4));
    vec3 hj = hash31(sd * 0.91 + fi * 7.77 + 1.3) * 0.5 + 0.5;
    float speed = 0.55 + 0.75 * hj.x;
    float dist = speed * (1.0 - exp(-1.6 * u)) * 1.5;
    float trail = (0.10 + 0.22 * speed) * (1.0 - 0.6 * u) * smoothstep(0.0, 0.08, u);
    vec3 pHead = dir * dist;
    vec3 pTail = dir * max(0.0, dist - trail);
    float vSeg, headD2, headS;
    float wake = fragmentGlow(roLocal, rd, pTail, pHead, 0.010 + 0.010 * hj.y, pix, maxTLocal, vSeg, headD2, headS);
    // Tumbling: a hot face turning toward and away from the eye
    float tumble = 0.55 + 0.45 * sin(tAge * (7.0 + 9.0 * hj.z) + fi * 2.3);
    float cool = smoothstep(0.05, 0.75 * (0.7 + 0.3 * hj.y), u);
    vec3 hot = mix(vec3(1.0, 0.86, 0.55), vec3(0.85, 0.22, 0.04), cool);
    float headW = max(0.022 + 0.02 * hj.x, pix * 1.5 * length(pHead - roLocal));
    float head = (headS < maxTLocal)
      ? exp(-headD2 / (headW * headW)) * ((0.022 + 0.02 * hj.x) / headW)
      : 0.0;
    float fade = 1.0 - smoothstep(0.6 * (0.7 + 0.3 * hj.z), 0.98, u);
    total += (hot * head * (1.6 * tumble) + vec3(0.55, 0.12, 0.03) * wake * pow(vSeg, 2.5) * 0.7) * fade;
  }

  for (int i = 0; i < SPARKS; i++) {
    float fi = float(i) + 40.0;
    vec3 dir = normalize(hash31(sd * 1.71 + fi * 13.91 + 0.7) + vec3(1e-4));
    vec3 hj = hash31(sd * 0.37 + fi * 5.13 + 2.9) * 0.5 + 0.5;
    float speed = 1.2 + 1.6 * hj.x;
    float sparkLife = 0.35 + 0.45 * hj.y;
    float k = clamp(u / sparkLife, 0.0, 1.0);
    float dist = speed * (1.0 - exp(-3.0 * u)) * 1.2;
    // The streak is the distance it covered in the last instant: long while
    // it is fast, shrinking to a dot as it slows
    float trail = (0.06 + 0.5 * speed * exp(-3.0 * u)) * smoothstep(0.0, 0.05, u);
    vec3 pHead = dir * dist;
    vec3 pTail = dir * max(0.0, dist - trail);
    float vSeg, headD2, headS;
    float g = fragmentGlow(roLocal, rd, pTail, pHead, 0.0035 + 0.003 * hj.z, pix, maxTLocal, vSeg, headD2, headS);
    vec3 col = mix(vec3(1.0, 0.93, 0.75), vec3(1.0, 0.45, 0.08), smoothstep(0.0, 0.5, k));
    col = mix(col, vec3(0.6, 0.08, 0.01), smoothstep(0.5, 1.0, k));
    float fade = 1.0 - smoothstep(0.55, 1.0, k);
    total += col * g * pow(vSeg, 1.6) * fade * 1.3;
  }

  return total * debEnv;
}

void main() {
  float t = animSpeed * age;
  float sd = seed * 61.7;

  vec3 ro = eye;
  vec3 rd = normalize(pos - eye);
  // The angle one pixel subtends (taken before any discard or branch)
  float pix = max(length(fwidth(rd)), 1e-5);

  // Oversized bounding sphere matching the billboard overshoot (QUAD_SCALE = 2.45).
  const float BOUND = 2.25;
  vec3 oc = ro - origin;
  float b = dot(oc, rd);
  float c = dot(oc, oc) - (size * BOUND) * (size * BOUND);
  float h = b * b - c;
  if (h < 0.0) {
    discard;
  }
  h = sqrt(h);
  float sceneDWorld = readSceneDepthWorld();
  float tSphereFar = -b + h;
  float tNear = max(0.0, -b - h);
  float tFar = min(tSphereFar, sceneDWorld);
  if (tFar <= tNear) {
    discard;
  }

  // Step size follows the full sphere chord so clamping `tFar` against an
  // enclosed vessel stops the march early instead of compressing all steps
  // into a thin foreground sliver.
  float span = tSphereFar - tNear;
  // Fewer steps for a small one on screen; each step's opacity stands for
  // the MAX_STEPS steps it replaces, so it looks the same
  int steps = stepCount > 0.5 ? clamp(int(stepCount + 0.5), 8, MAX_STEPS) : MAX_STEPS;
  float baseStep = span / float(steps);
  float stepShare = float(MAX_STEPS) / float(steps);

  // Normalized lifetime u in [0, 1]
  float u = life > 0.0 ? clamp(age / life, 0.0, 1.0) : clamp(age / 2.2, 0.0, 1.0);

  // Fast initial expansion, decelerating smoothly inside BOUND
  float R = 1.28 * (1.0 - exp(-2.2 * t));
  float ph = 1.75 * t + sd;

  float env = 1.0;
  if (life > 0.0) {
    env = smoothstep(0.0, 0.035, u) * (1.0 - smoothstep(0.62, 0.995, u));
  }

  // 3 seed-driven asymmetric reactor breach jet directions
  vec3 jet0 = normalize(hash31(sd * 0.73 + 1.7) + vec3(1e-4));
  vec3 jet1 = normalize(hash31(sd * 1.41 + 5.3) + vec3(1e-4));
  vec3 jet2 = normalize(hash31(sd * 2.19 + 9.1) + vec3(1e-4));

  // Jittered entry kills slice banding. Interleaved gradient noise, not the
  // fract(sin(dot(...)) * 43758) hash: at supersampled pixel coordinates its
  // argument runs to ~1e5, where GPU sin is too coarse, and it fell into
  // stripes across the screen.
  float jit = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
  float s = tNear + baseStep * jit * 1.5;

  vec3 accum = vec3(0.0);
  float trans = 1.0;

  for (int i = 0; i < MAX_STEPS; i++) {
    if (i >= steps || s >= tFar || trans < 0.04) {
      break;
    }
    vec3 lp = (ro + rd * s - origin) / size;
    float heat = 0.0;
    float sparkC = 0.0;
    float raw = fireDensity(lp, R, u, t, ph, sd, jet0, jet1, jet2, heat, sparkC) * env;

    if (raw > 0.004) {
      float dens = raw * exp(-0.78 * max(0.0, age));
      // Emphasize hot inner veins against cooler, darker outer smoke billows
      float hCurve = pow(clamp(heat, 0.0, 1.15), 1.45);

      // High-contrast blackbody ramp: dark soot-crimson -> molten orange -> gold -> white-hot
      vec3 col = mix(vec3(0.06, 0.006, 0.002), vec3(0.85, 0.12, 0.008),
                     smoothstep(0.05, 0.42, hCurve));
      col = mix(col, vec3(1.0, 0.48, 0.04), smoothstep(0.42, 0.72, hCurve));
      col = mix(col, vec3(1.0, 0.90, 0.56), smoothstep(0.72, 0.96, hCurve));
      col = mix(col, vec3(0.92, 0.97, 1.0), smoothstep(0.96, 1.15, hCurve) * 0.90);

      // Incandescent volume sparks
      col += vec3(1.0, 0.84, 0.50) * sparkC * 0.95;

      // Global thermal cooling as the fireball expands and dissipates
      col *= mix(vec3(1.0), vec3(0.95, 0.38, 0.16), smoothstep(0.35, 0.92, u));

      // Subtle high-frequency plasma shimmer
      float fl = 1.0 + 0.08 * sin(31.0 * age + sd * 1.71)
                      * sin(17.3 * age + sd * 0.53);

      // HDR ignition flash boost (triggers bloom on detonation)
      float flashBoost = 1.0 + 3.4 * exp(-age * 8.5);
      col *= 1.05 * fl * flashBoost;

      // Moderate per-step optical depth so rays penetrate deep into hot inner cracks
      float a = 1.0 - pow(1.0 - clamp(dens * 3.8, 0.0, 0.62), stepShare);
      accum += trans * col * a;
      trans *= 1.0 - a;
      s += baseStep;
    } else {
      s += baseStep * 1.15;
    }
  }

  // Add analytical 3D shockwave ring + flying glowing hull debris streaks
  vec3 roLocal = oc / size;
  float maxTLocal = sceneDWorld / max(size, 1e-6);
  vec3 shockCol = evalShockwaveRing(roLocal, rd, u, ph, sd, maxTLocal);
  vec3 debrisCol = evalDebrisStreaks(roLocal, rd, u, sd, age, pix, maxTLocal);

  // Brief blinding center flash corona (non-spherical star-like core pulse)
  float tCorona = max(0.0, -dot(roLocal, rd));
  float dRayCenter = length(cross(roLocal, rd));
  float corona = (tCorona < maxTLocal)
    ? exp(-dRayCenter * dRayCenter * 18.0) * exp(-age * 9.5) * env
    : 0.0;
  vec3 flashCore = vec3(0.85, 0.93, 1.0) * corona * 2.2;

  vec3 combined = accum + shockCol * (0.45 + 0.55 * trans) + debrisCol + flashCore;

  // Linear HDR output with a hue-preserving peak soft-shoulder so ignition cores
  // stay above the bloom threshold while dark embers remain linear for scene tonemapping.
  const float PEAK = 4.0;
  vec3 outc = max(combined, vec3(0.0));
  float peak = max(max(outc.r, outc.g), outc.b);
  outc *= 1.0 / (1.0 + peak / PEAK);

  outColor = vec4(outc, 1.0);
}
