#include fragment
#include math
#include gamma
#include color
#include noise
#include draw_block

#define time         (drawUser[0].x)
#define cloudFill    (drawUser[0].y)
#define cloudFade    (drawUser[0].z)
#define harvestPulse (drawUser[0].w)

#group 1
layout(std140) uniform MaterialParams {
  vec3 primaryColor;    // element body hue (linear-friendly RGB)
  float seed;           // deterministic per-cloud seed
  vec3 accentColor;     // sunlit/ionized filament highlight hue
  float density;        // base optical density
};
uniform sampler2D sceneDepth; // opaque pass linear depth (zBufferL)

in vec3 objPos;

/* True 3D Volumetric Gas Cloud (raymarched inside an inward-facing unit sphere
   rendered with CullFace.Front, depthTest=false, depthWrite=false, BlendMode.Alpha).

   Features:
     * Sweeping multi-lobe organic nebula silhouette (4 deterministic offset
       ellipsoid lobes per seed so no cloud looks like a plain sphere).
     * 3D domain-warped fBm billows + delicate ionized ridge filaments that
       slowly swirl and breathe in space.
     * Single-tap directional self-shadowing toward starDir + dual-lobe
       Henyey-Greenstein phase scattering (forward silver-lining & back-glow).
     * Exact per-pixel depth clipping against sceneDepth (zBufferL) so the
       player ship, asteroids, and stations sit cleanly INSIDE the mist.
     * Smooth near-camera comfort fade and twinkling 3D ionized dust motes
       when flying inside the cloud while siphoning gas.
*/

uint cloudHash(uint x) {
    x ^= x >> 16u;
    x *= 0x7feb352du;
    x ^= x >> 15u;
    x *= 0x846ca68bu;
    x ^= x >> 16u;
    return x;
}

float cloudRand(int idx, int ch) {
    uint h = cloudHash(floatBitsToUint(seed) ^ cloudHash(uint(idx * 8 + ch) + 0x9e3779b9u));
    return float(h >> 8u) * (1.0 / 16777216.0);
}

float hash31(ivec3 p) {
    uint h = cloudHash(uint(p.x) * 73856093u ^ uint(p.y) * 19349663u ^ uint(p.z) * 83492791u
                     ^ floatBitsToUint(seed));
    return float(h >> 8u) * (1.0 / 16777216.0);
}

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

const mat3 kOctTurn = mat3(0.00, 0.80, 0.60, -0.80, 0.36, -0.48, -0.60, -0.48, 0.64);

// Jimenez Interleaved Gradient Noise: blue-noise-like screen jitter to hide steps
float ign(vec2 pix) {
    return fract(52.9829189 * fract(dot(pix, vec2(0.06711056, 0.00583715))));
}

float hgPhase(float cosTheta, float g) {
    float g2 = g * g;
    float denom = max(1.0 + g2 - 2.0 * g * cosTheta, 0.05);
    return (1.0 - g2) / (denom * sqrt(denom));
}

vec2 intersectSphere(vec3 ro, vec3 rd, float rad) {
    float b = dot(ro, rd);
    float c = dot(ro, ro) - rad * rad;
    float h = b * b - c;
    if (h <= 0.0) return vec2(1e20, -1e20);
    h = sqrt(h);
    return vec2(-b - h, -b + h);
}

// Organic 4-lobe nebula envelope inside unit sphere |p| <= 1
float cloudEnvelope(vec3 p, vec3 l1, vec3 l2, vec3 l3) {
    float r = length(p);
    if (r >= 0.995) return 0.0;
    // Slight equatorial flattening like a real interstellar gas pocket
    vec3 pe = vec3(p.x, p.y * 1.18, p.z);
    float d0 = length(pe) / 0.64;
    float d1 = length((p - l1) * vec3(0.95, 1.25, 1.05)) / 0.54;
    float d2 = length((p - l2) * vec3(1.10, 1.15, 0.90)) / 0.50;
    float d3 = length((p - l3) * vec3(0.90, 1.30, 1.10)) / 0.46;

    float e0 = smoothstep(1.0, 0.12, d0);
    float e1 = smoothstep(1.0, 0.16, d1) * 0.85;
    float e2 = smoothstep(1.0, 0.16, d2) * 0.80;
    float e3 = smoothstep(1.0, 0.18, d3) * 0.72;
    float env = max(max(e0, e1), max(e2, e3));
    // Hard-zero safety feather before unit sphere boundary so no silhouette seam ever shows
    float edgeGuard = smoothstep(0.99, 0.76, r);
    return env * edgeGuard;
}

// Evaluate volumetric gas density + filament ridge intensity at local point p
// (4 vnoise3 calls instead of 7: 2-tap swirl warp + 2-octave fBm reusing octave 2 for ridge)
vec2 sampleCloud(vec3 p, float cosA, float sinA, vec3 drift, vec3 l1, vec3 l2, vec3 l3) {
    float env = cloudEnvelope(p, l1, l2, l3);
    if (env <= 0.002) return vec2(0.0);

    vec3 pr = vec3(cosA * p.x + sinA * p.z, p.y, -sinA * p.x + cosA * p.z);
    vec3 q = pr * 2.35;
    vec3 qw = q * 0.85;
    float w1 = vnoise3(qw + drift);
    float w2 = vnoise3(qw - drift.yzx + vec3(7.3, 2.9, 11.1));
    vec3 warp = vec3(w1, w2, 1.0 - 0.5 * (w1 + w2)) - 0.5;

    vec3 p1 = q + warp * 1.45;
    float o1 = vnoise3(p1);
    float o2 = vnoise3(kOctTurn * p1 * 2.04 + vec3(13.7, 7.1, 19.3));
    float billows = 0.65 * o1 + 0.35 * o2;
    float filament = pow(1.0 - abs(2.0 * o2 - 1.0), 2.3);

    // Carve wispy cavities while keeping lush billowing folds
    float sculpted = smoothstep(0.24, 0.80, billows * 0.86 + filament * 0.24);
    float dens = env * sculpted;
    float ridgeMask = env * filament * smoothstep(0.30, 0.78, billows);
    return vec2(dens, ridgeMask);
}

// Fast 1-tap broad self-shadow density toward the star (7x cheaper than full sampleCloud)
float sampleCloudShadow(vec3 p, float cosA, float sinA, vec3 drift, vec3 l1, vec3 l2, vec3 l3) {
    float env = cloudEnvelope(p, l1, l2, l3);
    if (env <= 0.002) return 0.0;
    vec3 pr = vec3(cosA * p.x + sinA * p.z, p.y, -sinA * p.x + cosA * p.z);
    float n = vnoise3(pr * 2.2 + drift);
    return env * smoothstep(0.22, 0.82, n);
}

void main() {
    if (cloudFade <= 0.001) discard;

    vec3 cloudOrigin = mWorld[3].xyz;
    float worldScale = max(length(mWorld[0].xyz), 1e-6);

    vec3 ro = (eye - cloudOrigin) / worldScale;
    vec3 rd = normalize(pos - eye);
    vec3 sunDir = normalize(starDir);

    // Opaque scene depth clipping (ships, asteroids, planets, stations)
    ivec2 depthSize = textureSize(sceneDepth, 0);
    ivec2 pix = clamp(ivec2(gl_FragCoord.xy), ivec2(0), depthSize - ivec2(1));
    float sceneDWorld = texelFetch(sceneDepth, pix, 0).x;
    float maxTLocal = (sceneDWorld > 0.0) ? (sceneDWorld / worldScale) : 1e20;

    vec2 tHit = intersectSphere(ro, rd, 1.0);
    if (tHit.y <= 0.0) discard;
    float tStart = max(0.0, tHit.x);
    float tEnd   = min(maxTLocal, tHit.y);
    if (tEnd <= tStart + 1e-5) discard;

    // Deterministic asymmetric nebula lobes for this cloud's seed
    vec3 l1 = normalize(vec3(cloudRand(1, 0) - 0.5, (cloudRand(1, 1) - 0.5) * 0.55, cloudRand(1, 2) - 0.5)) * (0.30 + cloudRand(1, 3) * 0.16);
    vec3 l2 = normalize(vec3(cloudRand(2, 0) - 0.5, (cloudRand(2, 1) - 0.5) * 0.55, cloudRand(2, 2) - 0.5)) * (0.28 + cloudRand(2, 3) * 0.16);
    vec3 l3 = normalize(vec3(cloudRand(3, 0) - 0.5, (cloudRand(3, 1) - 0.5) * 0.55, cloudRand(3, 2) - 0.5)) * (0.26 + cloudRand(3, 3) * 0.16);

    // Hoist swirl trig & advection drift once per pixel
    float swirlA = time * 0.028;
    float cosA = cos(swirlA);
    float sinA = sin(swirlA);
    vec3 drift = vec3(time * 0.032, -time * 0.018, time * 0.024);

    float span = tEnd - tStart;
    float camDist = length(ro);
    float inside = 1.0 - smoothstep(0.75, 1.25, camDist);

    // Adaptive step budget (8..14 steps with IGN jitter keeps volume smooth at ~4.5x lower GPU cost)
    int steps = int(clamp(span * 9.0, 8.0, 14.0) + 0.5);
    float dt = span / float(steps);
    float jitter = 0.5 + (ign(gl_FragCoord.xy) - 0.5) * 0.35;

    // Scattering phase toward system star
    float cosTheta = dot(rd, sunDir);
    float phase = clamp(0.55 + 0.32 * hgPhase(cosTheta, 0.52) + 0.18 * hgPhase(cosTheta, -0.22), 0.42, 2.2);
    float silverLining = pow(max(cosTheta, 0.0), 6.0);

    vec3 colPrimary = linear(primaryColor);
    vec3 colAccent  = linear(accentColor);
    // Rich shadowed deep tone derived from primary color
    vec3 colDeep = colPrimary * vec3(0.32, 0.34, 0.42);

    float fill = clamp(cloudFill, 0.18, 1.0);
    float baseDensity = max(density, 0.5) * (0.55 + 0.65 * fill);
    // Slightly airier extinction when flying right inside so ship & HUD stay crisp
    float insideThin = mix(1.0, 0.62, inside);
    float extScale = baseDensity * insideThin * dt * 2.65;
    vec3 coreTint = mix(colPrimary, colAccent, 0.65);

    vec3 accum = vec3(0.0);
    float trans = 1.0;

    for (int i = 0; i < 14; ++i) {
        if (i >= steps || trans < 0.04) break;
        float tSample = tStart + (float(i) + jitter) * dt;
        vec3 p = ro + rd * tSample;

        vec2 sc = sampleCloud(p, cosA, sinA, drift, l1, l2, l3);
        float d = sc.x;
        if (d <= 0.002) continue;

        float ridge = sc.y;

        // Soft near-camera comfort fade so mist wraps smoothly around the canopy
        float nearComfort = smoothstep(0.015, 0.16, tSample);

        // Fast 1-tap directional self-shadowing toward star + radial core depth
        float sunDens = sampleCloudShadow(p + sunDir * 0.24, cosA, sinA, drift, l1, l2, l3);
        float lightTrans = exp(-sunDens * 2.4 * baseDensity);
        float coreProximity = smoothstep(0.85, 0.05, length(p));

        // Two-tone volumetric shading: deep shadowed folds -> primary body -> sunlit/ionized accent filaments
        vec3 bodyCol = mix(colDeep, colPrimary, 0.35 + 0.65 * lightTrans);
        float filamentGlow = clamp(ridge * (0.75 + 0.65 * harvestPulse) + lightTrans * 0.32, 0.0, 1.0);
        vec3 litCol = mix(bodyCol, colAccent, filamentGlow * 0.72);

        // Starlight scattering + forward silver-lining + soft ionized core emission
        vec3 sampleColor = litCol * (0.48 + 0.92 * lightTrans * phase)
                         + colAccent * silverLining * lightTrans * (0.35 + 0.55 * ridge)
                         + coreTint * coreProximity * (0.28 + 0.75 * harvestPulse) * (0.4 + 0.6 * ridge);

        // Subtle 3D twinkling ionized gas motes when flying close / inside
        if (inside > 0.05 && tSample < 0.95) {
            vec3 cellP = vec3(cosA * p.x + sinA * p.z, p.y, -sinA * p.x + cosA * p.z) * 14.0;
            ivec3 cell = ivec3(floor(cellP));
            float sparkleRoll = hash31(cell + ivec3(17, 43, 29));
            if (sparkleRoll > 0.955) {
                vec3 f = fract(cellP) - 0.5;
                float mote = smoothstep(0.32, 0.05, length(f));
                float tw = 0.5 + 0.5 * sin(time * 3.2 + sparkleRoll * 90.0);
                sampleColor += colAccent * mote * tw * inside * 2.2;
            }
        }

        float sigmaStep = d * nearComfort * extScale;
        float stepAlpha = 1.0 - exp(-sigmaStep);

        accum += trans * sampleColor * stepAlpha;
        trans *= (1.0 - stepAlpha);
    }

    // Distance fade far across the star system
    float firstDistWorld = tStart * worldScale;
    float farFade = clamp(1.0 - firstDistWorld / 3.0e5, 0.0, 1.0);
    float opacity = (1.0 - trans);
    float finalAlpha = clamp(opacity * cloudFade * farFade, 0.0, 0.94);
    if (finalAlpha < 1e-4) discard;

    vec3 finalColor = accum / max(opacity, 1e-4);
    outColor = vec4(finalColor, finalAlpha);
}
