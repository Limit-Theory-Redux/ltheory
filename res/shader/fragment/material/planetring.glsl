#include fragment
#include math
#include color
#include noise
#include draw_block

#define time (drawUser[0].x)      // ring rotation time (per draw)

#group 1
layout(std140) uniform MaterialParams {
  float rMin;
  float rMax;
  float ringHeight;     // vertical Gaussian sigma in local ring space
  float planetRadius;   // parent planet radius in local ring space
  float seed;
  float rotationSpeed;
  float twistFactor;
  int enableDebug;
  int debugMode;
  // The ring's look (RingRecipes.lua), linear albedo
  vec3 colInner;
  vec3 colMain;
  vec3 colOuter;
  vec3 colAccent;       // ringlets of another make
  vec3 colDust;         // the fine dust, seen against the star
  float opacity;
  float innerEnd;       // where the inner band ends, 0..1 across the ring
  float mainEnd;        // where the dense band ends
  float narrow;         // 1: a few thin ringlets
  float haze;           // 1: a smooth veil
  float clumps;         // 1: broken into arcs
  float sparkle;
};
uniform sampler2D sceneDepth; // opaque pass linear depth (zBufferL)

in vec3 objPos;

/* True 3D Volumetric Planetary Ring (raymarched inside a convex bounding
   cylinder rendered with CullFace.Front, depthTest=false, BlendMode.Alpha).

   Design goals across every angle & distance:
     * Far / oblique: sleek Saturn-like silhouette with razor-crisp C/B/A bands,
       Cassini & Encke divisions, multi-scale ringlets, each ring
       the colours of what it is made of, subtle B-ring spokes, and a soft planet umbra/penumbra
       shadow cast cleanly across the ring.
     * Grazing / edge-on: continuous 3D volumetric thickness (never collapses to
       a razor line, never flips lighting discontinuously across y = 0).
     * Backlit / dark side: dense B-ring core silhouettes richly in its own hue
       while translucent C/A ringlets glow with transmitted light and
       forward-scattered silver-lining toward the star.
     * Up close / flying inside: zero discrete discs; sculpted 3D orbital-sheared
       dust wisps and clear pockets envelope the ship with comfortable visibility,
       3D twinkling ice crystals, and exact per-pixel depth occlusion around
       every 3D asteroid rock and ship via zBufferL.
*/

// Exact integer hash (identical across Vulkan, Metal, DX12; no sin() drift).
uint ringHash(uint x) {
    x ^= x >> 16u;
    x *= 0x7feb352du;
    x ^= x >> 15u;
    x *= 0x846ca68bu;
    x ^= x >> 16u;
    return x;
}

float ringRandom(int index, int channel) {
    uint h = ringHash(floatBitsToUint(seed) ^ ringHash(uint(index * 8 + channel) + 0x9e3779b9u));
    return float(h >> 8u) * (1.0 / 16777216.0);
}

float ringOffset(int index) {
    return floor(ringRandom(index, 5) * 4096.0);
}

// Deterministic 3D integer hash -> [0, 1). One round of ringHash over the
// mixed lattice coordinates (three nested rounds cost 3x in every noise
// tap, eight taps a sample, with no visible gain).
float hash31(ivec3 p) {
    uint h = ringHash(uint(p.x) * 73856093u ^ uint(p.y) * 19349663u ^ uint(p.z) * 83492791u
                    ^ floatBitsToUint(seed));
    return float(h >> 8u) * (1.0 / 16777216.0);
}

// Seamless, precision-stable 3D smooth value noise
float vnoise3(vec3 p) {
    vec3 f = floor(p);
    vec3 u = fract(p);
    u = u * u * (3.0 - 2.0 * u);
    ivec3 i = ivec3(f);

    float n000 = hash31(i + ivec3(0, 0, 0));
    float n100 = hash31(i + ivec3(1, 0, 0));
    float n010 = hash31(i + ivec3(0, 1, 0));
    float n110 = hash31(i + ivec3(1, 1, 0));
    float n001 = hash31(i + ivec3(0, 0, 1));
    float n101 = hash31(i + ivec3(1, 0, 1));
    float n011 = hash31(i + ivec3(0, 1, 1));
    float n111 = hash31(i + ivec3(1, 1, 1));

    float nx00 = mix(n000, n100, u.x);
    float nx10 = mix(n010, n110, u.x);
    float nx01 = mix(n001, n101, u.x);
    float nx11 = mix(n011, n111, u.x);

    return mix(mix(nx00, nx10, u.y), mix(nx01, nx11, u.y), u.z);
}

// 2-octave 3D fBm for sculpted dust billows
float fbm3(vec3 p) {
    return 0.65 * vnoise3(p) + 0.35 * vnoise3(p * 2.07 + vec3(13.7, 7.1, 19.3));
}

// 1D deterministic smooth noise (radial ringlets)
float vnoise1(float x) {
    float f = floor(x);
    float u = fract(x);
    u = u * u * (3.0 - 2.0 * u);
    int i = int(f);
    float a = float(ringHash(uint(i) * 2654435761u ^ floatBitsToUint(seed)) >> 8u) * (1.0 / 16777216.0);
    float b = float(ringHash(uint(i + 1) * 2654435761u ^ floatBitsToUint(seed)) >> 8u) * (1.0 / 16777216.0);
    return mix(a, b, u);
}

float fbm1(float x) {
    return 0.65 * vnoise1(x) + 0.35 * vnoise1(x * 2.03 + 31.7);
}

// Jimenez Interleaved Gradient Noise: blue-noise-like screen jitter to hide steps
float ign(vec2 pix) {
    return fract(52.9829189 * fract(dot(pix, vec2(0.06711056, 0.00583715))));
}

// 1 inside [a, b], easing in and out over `soft`.
float band(float x, float a, float b, float soft) {
    return smoothstep(a - soft, a + soft, x) * (1.0 - smoothstep(b - soft, b + soft, x));
}

// Henyey-Greenstein phase function (normalized to 1.0 when g = 0)
float hgPhase(float cosTheta, float g) {
    float g2 = g * g;
    float denom = max(1.0 + g2 - 2.0 * g * cosTheta, 0.05);
    return (1.0 - g2) / (denom * sqrt(denom));
}

// Analytic sphere intersection: returns (tNear, tFar), tFar < 0 if miss
vec2 intersectSphere(vec3 ro, vec3 rd, float rad) {
    float b = dot(ro, rd);
    float c = dot(ro, ro) - rad * rad;
    float h = b * b - c;
    if (h <= 0.0) return vec2(1e20, -1e20);
    h = sqrt(h);
    return vec2(-b - h, -b + h);
}

struct RingParams {
    float cEnd;
    float bEnd;
    float aStart;
    float encke;
    float gapP[6];
    float gapW[6];
    float gapS[6];
    float off10;
    float off11;
    float off12;
    float off13;
    float off14;
    float off15;
    vec3 shade;     // what light keeps after passing through the ring: its hue
};

RingParams buildRingParams() {
    RingParams rp;
    rp.cEnd = innerEnd;
    rp.bEnd = mainEnd;
    float cassini = 0.055 + 0.032 * ringRandom(1, 1);
    rp.aStart = rp.bEnd + cassini;
    rp.encke = mix(rp.aStart, 1.0, 0.72 + 0.14 * ringRandom(1, 2));

    for (int i = 0; i < 6; i++) {
        rp.gapP[i] = 0.06 + 0.88 * ringRandom(2 + i, 0);
        rp.gapW[i] = 0.0025 + 0.007 * ringRandom(2 + i, 1);
        rp.gapS[i] = 0.45 + 0.48 * ringRandom(2 + i, 2);
    }

    rp.off10 = ringOffset(10);
    rp.off11 = ringOffset(11);
    rp.off12 = ringOffset(12);
    rp.off13 = ringOffset(13);
    rp.off14 = ringOffset(14);
    rp.off15 = ringOffset(15);

    rp.shade = colMain / max(max(colMain.x, max(colMain.y, colMain.z)), 1e-3);
    return rp;
}

// Radial optical depth & rich band albedo with distance + step-footprint anti-aliasing
void evalRingBand(
    RingParams rp,
    float rNorm,
    vec2 dirRot,
    float sampleDist,
    float ringWidth,
    float drNorm,
    out float tau,
    out vec3 albedo)
{
    // Band structure: gossamer C ring, luminous semi-translucent B ring, crisp Cassini gap, airy A ring
    float stepSoft = drNorm * 0.65;
    tau = mix(0.065, 0.56, smoothstep(rp.cEnd - 0.025, rp.cEnd + 0.025, rNorm));
    tau *= mix(1.0, 0.56, smoothstep(rp.aStart - 0.01, rp.aStart + 0.025, rNorm));
    tau *= 1.0 - 0.97 * band(rNorm, rp.bEnd, rp.aStart, max(0.004, stepSoft));
    // Attenuate sub-step narrow gaps smoothly so grazing rays don't alias across them
    float enckeVis = 1.0 - smoothstep(0.006, 0.025, drNorm);
    tau *= 1.0 - 0.94 * enckeVis * band(rNorm, rp.encke - 0.005, rp.encke + 0.005, max(0.0022, stepSoft));

    for (int i = 0; i < 6; i++) {
        float gw = rp.gapW[i];
        float gVis = 1.0 - smoothstep(gw * 1.2, gw * 4.5, drNorm);
        tau *= 1.0 - rp.gapS[i] * gVis * band(rNorm, rp.gapP[i] - gw, rp.gapP[i] + gw, max(gw * 0.55, stepSoft));
    }

    // Crisp multi-scale ringlets with both distance AND step-size Nyquist anti-aliasing
    float lodCoarse = 1.0 - smoothstep(0.010, 0.042, drNorm);
    float lodMid  = (1.0 - smoothstep(ringWidth * 2.2, ringWidth * 9.0, sampleDist))
                  * (1.0 - smoothstep(0.0018, 0.0075, drNorm));
    float lodFine = (1.0 - smoothstep(ringWidth * 0.4, ringWidth * 2.4, sampleDist))
                  * (1.0 - smoothstep(0.00045, 0.0020, drNorm));
    float n1 = mix(0.5, fbm1(rNorm * 44.0 + rp.off10), lodCoarse);
    float n2 = mix(0.5, fbm1(rNorm * 220.0 + rp.off11), lodMid);
    float n3 = mix(0.5, vnoise1(rNorm * 840.0 + rp.off12), lodFine);
    float ringlets = 0.50 * n1 + 0.34 * n2 + 0.16 * n3;
    // Strong translucent-lane vs bright-ringlet contrast
    tau *= mix(0.22 + 1.48 * smoothstep(0.10, 0.90, ringlets), 0.96, haze);

    // A few thin ringlets with next to nothing between them
    if (narrow > 0.0) {
        float strand = smoothstep(0.60, 0.72, fbm1(rNorm * 30.0 + rp.off13));
        tau *= mix(1.0, 0.05 + 1.5 * mix(0.24, strand, lodCoarse), narrow);
    }

    // Broken into arcs and banks, longer round the planet than across the ring
    if (clumps > 0.0) {
        float bank = 0.6 * vnoise3(vec3(dirRot * 3.2, rNorm * 4.0)) + 0.4 * vnoise3(vec3(dirRot * 11.0, rNorm * 9.0 + 5.0));
        tau *= mix(1.0, 0.12 + 1.6 * smoothstep(0.36, 0.68, bank), clumps);
    }

    // Seamless radial spokes across the B ring (uses cos/sin dirRot -> zero atan seam!)
    float inB = band(rNorm, rp.cEnd + 0.03, rp.bEnd - 0.03, 0.03);
    if (inB > 0.001) {
        float spokeN = vnoise3(vec3(dirRot * 9.5, rNorm * 2.5 + rp.off13 * 0.01));
        tau *= 1.0 - inB * 0.26 * smoothstep(0.56, 0.85, spokeN);
    }

    // Soft radial taper to exact zero at rMin and rMax
    tau *= smoothstep(0.0, 0.03, rNorm) * (1.0 - smoothstep(0.97, 1.0, rNorm));
    tau = max(tau * opacity, 0.0);

    // Three bands of their own colours, with broad zones and fine ringlets
    // of the accent all through them
    albedo = mix(colInner, colMain, smoothstep(rp.cEnd - 0.05, rp.cEnd + 0.05, rNorm));
    albedo = mix(albedo, colOuter, smoothstep(rp.aStart - 0.02, rp.aStart + 0.04, rNorm));
    float zone = smoothstep(0.46, 0.74, fbm1(rNorm * 9.0 + rp.off15));
    float hue = mix(0.5, fbm1(rNorm * 135.0 + rp.off14), (0.45 + 0.55 * lodMid) * lodCoarse);
    float strands = mix(0.3, smoothstep(0.42, 0.78, hue), lodCoarse);
    albedo = mix(albedo, colAccent, clamp(0.55 * zone + 0.50 * strands, 0.0, 0.85));
    float fineTint = mix(0.5, vnoise1(rNorm * 460.0 + rp.off15), lodFine);
    albedo *= 0.76 + 0.48 * fineTint;
}

// Planet umbra + soft angular penumbra shadow cast onto the ring volume
float evalPlanetShadow(vec3 p, vec3 sunDir, float rPlanet, float stepSize) {
    if (rPlanet <= 0.0) return 1.0;
    float proj = dot(p, sunDir);
    if (proj >= 0.0) return 1.0;
    vec3 perp = p - sunDir * proj;
    float dAxis = length(perp);
    float penumbra = max(max(rPlanet * 0.028, (-proj) * 0.012), stepSize * 0.45);
    return smoothstep(rPlanet - penumbra, rPlanet + penumbra, dAxis);
}

// March one continuous segment [tA, tB] inside the annular ring volume
void marchSegment(
    vec3 ro,
    vec3 rd,
    vec3 sunLocal,
    float tA,
    float tB,
    int steps,
    float jitter,
    float sigma,
    float ringWidth,
    float rPlanet,
    float phase,
    float forwardLobe,
    float pathScale,
    RingParams rp,
    inout vec3 accum,
    inout float trans,
    inout float debugAccum,
    inout float debugWeight)
{
    if (tB <= tA || steps <= 0 || trans < 0.012) return;

    float segLen = tB - tA;
    float ds = segLen / float(steps);
    float invGaussNorm = 1.0 / max(2.506628 * sigma, 1e-6);
    float sunYAbs = abs(sunLocal.y);
    float sunSign = (sunLocal.y >= 0.0) ? 1.0 : -1.0;
    float equatorialBlend = smoothstep(0.0, 0.25, sunYAbs);
    float invSunMu = 1.0 / max(sunYAbs, 0.30);

    // Per-step footprint in radial-band and 3D-noise units (Nyquist anti-aliasing)
    float rdHoriz = length(rd.xz);
    float drNorm = ds * rdHoriz / max(ringWidth, 1e-6);
    float stepHorizSigma = ds * rdHoriz / max(sigma, 1e-4);
    float stepVertSigma  = ds * abs(rd.y) / max(sigma, 1e-4);
    float broadStepCell  = max(stepHorizSigma * (0.22 / 2.4), stepVertSigma * 1.55);
    float fineStepCell   = max(stepHorizSigma * (0.75 / 2.0), stepVertSigma * 2.4);
    float broadStepLod   = 1.0 - smoothstep(0.55, 1.85, broadStepCell);
    float fineStepLod    = 1.0 - smoothstep(0.45, 1.35, fineStepCell);
    float glintStepLod   = 1.0 - smoothstep(0.55, 1.65, ds * (3.2 / max(sigma, 1e-4)));

    vec3 halfVec = normalize(sunLocal - rd);

    // The band profile (gaps, ringlets, spokes, tint) depends on the radius
    // alone, to within what a pixel shows: re-evaluated only once the march
    // has moved radially by more than the finest ringlet resolves. Seen from
    // outside, a ray crosses the thin sheet at almost one radius, so most of
    // its steps reuse one evaluation.
    float bandEps = 0.00025;
    float cachedR = -1.0;
    float tau = 0.0;
    vec3 albedo = vec3(0.0);

    for (int i = 0; i < 48; i++) {
        if (i >= steps || trans < 0.012) break;

        float s = tA + (float(i) + jitter) * ds;
        vec3 p = ro + rd * s;
        float r = length(p.xz);
        float rNorm = (r - rMin) / max(ringWidth, 1e-6);

        if (rNorm <= 0.0 || rNorm >= 1.0) continue;

        float yn = p.y / sigma;
        float absYn = abs(yn);
        if (absYn >= 3.15) continue;

        // Kepler differential orbital drift (seamless 2D rotation — zero atan seam)
        float spin = time * rotationSpeed * 0.02 * (1.6 - rNorm);
        float cs = cos(spin);
        float sn = sin(spin);
        vec2 pRot = vec2(p.x * cs - p.z * sn, p.x * sn + p.z * cs);
        vec2 dirRot = pRot / max(r, 1e-6);

        // Distance-adaptive 3D volumetric cloud detail (0 afar -> 1 close up / inside)
        float nearDetail = (1.0 - smoothstep(ringWidth * 0.10, ringWidth * 1.15, s)) * broadStepLod;
        float closeDetail = (1.0 - smoothstep(sigma * 3.0, sigma * 26.0, s)) * fineStepLod;

        // Sculpted 3D billowing dust wisps & clear pockets (sleek horizontal orbital ribbons)
        float wisp = 1.0;
        float yWarp = 0.0;
        float cloudHi = 0.5;
        if (nearDetail > 0.005) {
            // Wider horizontally than vertically so dust streams in orbital ribbons
            vec3 cCoord = vec3(pRot * (0.22 / max(sigma * 2.4, 1e-4)), yn * 1.55);
            float fBroad = fbm3(cCoord + vec3(rp.off10 * 0.01, rp.off11 * 0.01, 0.0));
            float fFine = (closeDetail > 0.01)
                ? fbm3(vec3(pRot * (0.75 / max(sigma * 2.0, 1e-4)), yn * 2.4) + vec3(7.3, 11.9, 3.1))
                : 0.5;
            float cloudMix = mix(fBroad, 0.58 * fBroad + 0.42 * fFine, closeDetail);
            cloudHi = cloudMix;

            // Gentle organic vertical undulation
            yWarp = (fBroad - 0.5) * 0.55 * nearDetail;

            // Sculpted wispy filaments + clear pockets so asteroids & planet peek through
            float sculpted = pow(smoothstep(0.22, 0.85, cloudMix), 1.35) * 2.05;
            float wispyFloor = 0.12 + 0.88 * sculpted;
            wisp = mix(1.0, wispyFloor, nearDetail * 0.86);
        }

        float ynWarped = yn + yWarp;
        float vertGauss = exp(-0.5 * ynWarped * ynWarped);
        float vertEdge = 1.0 - smoothstep(2.25, 3.15, absYn);

        if (abs(rNorm - cachedR) > bandEps) {
            evalRingBand(rp, rNorm, dirRot, s, ringWidth, drNorm, tau, albedo);
            cachedR = rNorm;
        }

        // Local volumetric extinction coefficient:
        // `pathScale` keeps horizontal in-ring sightlines atmospheric (~15-30% clear
        // pockets + sculpted golden dust banks) instead of opaque cream whiteout,
        // while preserving full physical optical depth from outside/oblique angles.
        float density = tau * invGaussNorm * vertGauss * vertEdge * wisp * pathScale;
        if (density <= 1e-6) continue;

        // Soft camera near-fade so dust smoothly envelops the ship without clipping pops
        float camSoft = smoothstep(0.0, sigma * 0.14, s);
        float stepTau = density * ds * camSoft;
        if (stepTau < 1e-4) continue;
        float stepAlpha = 1.0 - exp(-stepTau);

        if (enableDebug != 0) {
            float dbgVal = (debugMode == 1) ? rNorm : clamp(tau * 0.5, 0.0, 1.0);
            debugAccum += trans * dbgVal * stepAlpha;
            debugWeight += trans * stepAlpha;
        }

        // --- Physically inspired continuous 3D illumination ---
        // 1. Planet umbra + soft penumbra shadow
        float pShadow = evalPlanetShadow(p, sunLocal, rPlanet, ds);

        // 2. Continuous vertical self-shadowing (zero flip when crossing y = 0)
        float ySun = yn * sunSign;
        float aboveFrac = 1.0 / (1.0 + exp(1.85 * ySun));
        aboveFrac = mix(0.5, aboveFrac, equatorialBlend);
        float sunColTau = tau * aboveFrac * invSunMu;

        // Beer-Lambert direct sunlight + warm interior multiple-scattering
        float directTrans = exp(-sunColTau * 0.82);
        float multiScatter = 0.14 + 0.28 * exp(-sunColTau * 0.24);

        // 3D cloud self-shading: sunlit crests brighter, dense underbellies richer in hue
        float cloudShade = mix(1.0, 0.62 + 0.65 * smoothstep(0.25, 0.80, cloudHi) * (0.4 + 0.6 * directTrans), nearDetail);
        vec3 shadowTint = mix(rp.shade, vec3(1.0), directTrans);

        // Subtle cool-blue planetshine inside the planet's eclipse umbra
        float nearPlanet = (rPlanet > 0.0) ? (1.0 - smoothstep(rPlanet, rMax, r)) : 0.0;
        vec3 planetBounce = vec3(0.018, 0.025, 0.042) * (0.35 + 0.65 * nearPlanet);

        float litScalar = (directTrans * phase * 0.92 + multiScatter * (0.55 + 0.45 * sunYAbs)) * cloudShade * pShadow;
        vec3 sampleColor = albedo * shadowTint * litScalar * starColor + albedo * planetBounce;

        // Luminous scattered dust halo so thin translucent bands still shimmer brightly
        float glowStrength = sqrt(max(1.0 - exp(-tau * 1.15), 0.0)) * pShadow;
        sampleColor += colDust * starColor * glowStrength * (0.09 + 0.14 * directTrans + 0.40 * forwardLobe * exp(-sunColTau * 0.30));

        // Subtle saturation lift so the bands read richly after tonemapping
        sampleColor = max(mix(vec3(lum(sampleColor)), sampleColor, 1.22), vec3(0.0));

        // 3D volumetric ice-crystal glints suspended in depth up close
        float glintVis = nearDetail * glintStepLod;
        if (glintVis > 0.10 && pShadow > 0.25 && tau > 0.025) {
            float cellScale = 3.2 / max(sigma, 1e-4);
            ivec3 cell = ivec3(floor(vec3(pRot.x * cellScale, yn * 4.0, pRot.y * cellScale)));
            float pick = hash31(cell);
            if (pick > 0.980) {
                float rate = 2.0 + 5.5 * hash31(cell + ivec3(17, 3, 29));
                float ph = 6.2831853 * hash31(cell + ivec3(5, 41, 13));
                float twinkle = pow(0.5 + 0.5 * sin(time * rate + ph), 4.0);
                vec3 crystalN = normalize(vec3(
                    hash31(cell + ivec3(7, 0, 0)) - 0.5,
                    hash31(cell + ivec3(0, 7, 0)) - 0.5,
                    hash31(cell + ivec3(0, 0, 7)) - 0.5
                ));
                float glint = 0.35 + 0.65 * pow(abs(dot(crystalN, halfVec)), 5.0);
                vec3 tint = mix(vec3(1.0, 0.88, 0.70), vec3(0.76, 0.90, 1.0), hash31(cell + ivec3(31, 11, 2)));
                float sBoost = twinkle * glint * glintVis * pShadow * vertGauss;
                sampleColor += tint * sBoost * 2.4 * sparkle;
            }
        }

        // Front-to-back premultiplied integration
        accum += trans * sampleColor * stepAlpha;
        trans *= (1.0 - stepAlpha);
    }
}

void main() {
    float ringWidth = max(rMax - rMin, 1e-5);
    float sigma = max(ringHeight, ringWidth * 0.013);
    float halfH = 3.2 * sigma;
    float rPlanet = (planetRadius > 0.0) ? planetRadius : (rMin * 0.55);

    // Exact camera ray in local ring space (orthonormal transpose, no matrix inverse)
    vec3 ringOrigin = mWorld[3].xyz;
    float worldScale = max(length(mWorld[0].xyz), 1e-6);
    vec3 axisX = mWorld[0].xyz / worldScale;
    vec3 axisY = mWorld[1].xyz / worldScale;
    vec3 axisZ = mWorld[2].xyz / worldScale;
    mat3 worldToLocal = transpose(mat3(axisX, axisY, axisZ));

    vec3 ro = (worldToLocal * (eye - ringOrigin)) / worldScale;
    vec3 rd = normalize(worldToLocal * normalize(pos - eye));
    vec3 sunLocal = normalize(worldToLocal * normalize(starDir));

    // Opaque scene depth clipping (planet, moons, asteroids, ship, stations)
    ivec2 depthSize = textureSize(sceneDepth, 0);
    ivec2 pix = clamp(ivec2(gl_FragCoord.xy), ivec2(0), depthSize - ivec2(1));
    float sceneDWorld = texelFetch(sceneDepth, pix, 0).x;
    float maxTLocal = (sceneDWorld > 0.0) ? (sceneDWorld / worldScale) : 1e20;

    // Analytic planet sphere fallback clip (protects standalone scenes without zBufferL)
    if (rPlanet > 0.0) {
        vec2 tPlanet = intersectSphere(ro, rd, rPlanet * 0.998);
        if (tPlanet.y > 0.0 && tPlanet.x > 0.0) {
            maxTLocal = min(maxTLocal, tPlanet.x);
        }
    }

    // 1. Intersect horizontal slab |y| <= halfH
    vec2 tSlab;
    if (abs(rd.y) < 1e-7) {
        if (abs(ro.y) > halfH) discard;
        tSlab = vec2(-1e20, 1e20);
    } else {
        float ty0 = (-halfH - ro.y) / rd.y;
        float ty1 = ( halfH - ro.y) / rd.y;
        tSlab = vec2(min(ty0, ty1), max(ty0, ty1));
    }

    // 2. Intersect outer cylinder r <= rMax and split around inner hole r < rMin
    vec2 roXZ = ro.xz;
    vec2 rdXZ = rd.xz;
    float a = dot(rdXZ, rdXZ);

    vec2 seg0 = vec2(0.0, 0.0);
    vec2 seg1 = vec2(0.0, 0.0);

    if (a < 1e-10) {
        float r2 = dot(roXZ, roXZ);
        if (r2 < rMin * rMin || r2 > rMax * rMax) discard;
        seg0 = vec2(max(0.0, tSlab.x), min(maxTLocal, tSlab.y));
    } else {
        float b = dot(roXZ, rdXZ);
        float cOut = dot(roXZ, roXZ) - rMax * rMax;
        float discOut = b * b - a * cOut;
        if (discOut <= 0.0) discard;
        float sOut = sqrt(discOut);
        float tOut0 = (-b - sOut) / a;
        float tOut1 = (-b + sOut) / a;

        float tStart = max(0.0, max(tSlab.x, tOut0));
        float tEnd   = min(maxTLocal, min(tSlab.y, tOut1));
        if (tEnd <= tStart) discard;

        // Subtract inner hollow cylinder (skips empty planet hole completely)
        float cIn = dot(roXZ, roXZ) - rMin * rMin;
        float discIn = b * b - a * cIn;
        if (discIn <= 0.0) {
            seg0 = vec2(tStart, tEnd);
        } else {
            float sIn = sqrt(discIn);
            float tIn0 = (-b - sIn) / a;
            float tIn1 = (-b + sIn) / a;
            seg0 = vec2(tStart, min(tEnd, tIn0));
            seg1 = vec2(max(tStart, tIn1), tEnd);
        }
    }

    float len0 = max(0.0, seg0.y - seg0.x);
    float len1 = max(0.0, seg1.y - seg1.x);
    float totalLen = len0 + len1;
    if (totalLen <= 1e-6) discard;

    // Adaptive step budget: clean shadow edges afar, ultra-smooth up close & grazing
    float firstDist = (len0 > 0.0) ? seg0.x : seg1.x;
    float grazing = 1.0 - smoothstep(0.03, 0.36, abs(rd.y));
    // Steps follow how much structure the ray crosses: ~2 steps per sigma of
    // vertical sheet height so midpoint quadrature integrates the Gaussian
    // profile cleanly without needing aggressive screen-space dithering.
    float spanSigma = totalLen * (abs(rd.y) + 0.25 * length(rd.xz)) / sigma;
    int totalSteps = clamp(int(spanSigma * 1.25 + 0.5), 14, 32);

    // Keep horizontal in-ring sightlines airy and translucent so nearby rocks,
    // distant asteroid silhouettes, stars, and the planet read cleanly through
    // delicate sunlit dust ribbons.
    float camR = length(ro.xz);
    float insideRing = (1.0 - smoothstep(halfH * 0.85, halfH * 2.8, abs(ro.y)))
                     * smoothstep(rMin - ringWidth * 0.25, rMin, camR)
                     * (1.0 - smoothstep(rMax, rMax + ringWidth * 0.25, camR));
    float horizFactor = 1.0 - smoothstep(0.02, 0.32, abs(rd.y));
    float pathScale = mix(1.0, mix(0.24, 0.055, horizFactor), insideRing);
    // Gentle grazing relief outside so edge-on stays sleek and translucent too
    pathScale *= mix(1.0, 0.48, grazing * (1.0 - insideRing));

    // Inside the ring the whole screen is ring; keep a moderate 14-step budget
    // (combined with step-size Nyquist filtering) so dust stays smooth and fast.
    totalSteps = int(mix(float(totalSteps), 14.0, insideRing) + 0.5);

    int steps0 = 0;
    int steps1 = 0;
    if (len0 > 0.0 && len1 > 0.0) {
        steps0 = clamp(int(float(totalSteps) * (len0 / totalLen) + 0.5), 6, totalSteps - 6);
        steps1 = totalSteps - steps0;
    } else if (len0 > 0.0) {
        steps0 = totalSteps;
    } else {
        steps1 = totalSteps;
    }

    // Dual-lobe Henyey-Greenstein scattering phase (forward silver-lining + icy back-scatter)
    float cosTheta = dot(rd, sunLocal);
    float hgFwd  = hgPhase(cosTheta, 0.58);
    float hgBack = hgPhase(cosTheta, -0.26);
    float phase  = clamp(0.58 + 0.28 * hgFwd + 0.20 * hgBack, 0.42, 2.0);
    float forwardLobe = pow(max(cosTheta, 0.0), 7.0);

    RingParams rp = buildRingParams();
    // Smooth midpoint quadrature outside (zero screen-door IGN pattern);
    // add only very subtle centered jitter at extreme grazing / inside angles.
    float jitterAmp = mix(0.0, 0.16, max(insideRing, grazing * 0.5));
    float jitter = 0.5 + (ign(gl_FragCoord.xy) - 0.5) * jitterAmp;

    vec3 accum = vec3(0.0);
    float trans = 1.0;
    float debugAccum = 0.0;
    float debugWeight = 0.0;

    marchSegment(ro, rd, sunLocal, seg0.x, seg0.y, steps0, jitter, sigma, ringWidth, rPlanet,
        phase, forwardLobe, pathScale, rp, accum, trans, debugAccum, debugWeight);
    marchSegment(ro, rd, sunLocal, seg1.x, seg1.y, steps1, jitter, sigma, ringWidth, rPlanet,
        phase, forwardLobe, pathScale, rp, accum, trans, debugAccum, debugWeight);

    // Distance fade far across the star system to avoid sub-pixel shimmer
    float firstDistWorld = firstDist * worldScale;
    float farFade = clamp(1.0 - firstDistWorld / 1e7, 0.0, 1.0);
    float finalAlpha = clamp((1.0 - trans) * farFade, 0.0, 1.0);
    if (finalAlpha < 1e-4) discard;

    // Un-premultiply for straight BlendMode.Alpha (src.rgb * src.a + dst * (1 - src.a))
    vec3 finalColor = accum / max(1.0 - trans, 1e-4);

    if (enableDebug != 0) {
        float v = debugAccum / max(debugWeight, 1e-4);
        finalColor = vec3(v);
        finalAlpha = clamp(debugWeight, 0.0, 1.0);
    }

    outColor = vec4(finalColor, finalAlpha);
}
