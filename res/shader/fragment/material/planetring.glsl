#include fragment
#include deferred
#include math
#include draw_block

/* -- Planetary ring --------------------------------------------------------------
   A flat annulus (Primitive.Ring, the ring plane is the object's xz plane with
   the planet at the object origin) shaded as a thin layer of particles:

     * The radial structure is an optical depth: broad zones, a fractal of fine
       ringlets, a main division with a ringlet in it, narrow gaps and a narrow
       outer ringlet. Octaves finer than a pixel fade to their mean, so the
       bands do not shimmer from far away.
     * Clumps of particles (the ring's rocks, at a scale the asteroid meshes
       cannot fill) thicken and thin the ring along the orbit, rotate with it,
       and shade the ring next to them on the side away from the sun.
     * Light: single scattering through the layer, from the lit side (reflected)
       or seen from the other side (transmitted: thin parts glow, dense parts
       are dark), with a phase function where dusty thin parts scatter forward
       (bright when looking toward the sun through them).
     * The planet's shadow is a ray from the fragment toward the sun against the
       planet's sphere, with a penumbra that widens with the distance behind the
       planet and reddens like light through an atmosphere.
     * Planetshine: the planet's day side lights the ring a little; its night
       side does not.
----------------------------------------------------------------------------- */

#define time (drawUser[0].x)      // ring rotation time (per draw)

#group 1
layout(std140) uniform MaterialParams {
  float rMin;           // inner radius (object units)
  float rMax;           // outer radius (object units)
  float planetRadius;   // planet radius (object units); 0: no planet shadow or planetshine
  float seed;
  float rotationSpeed;  // radians per unit of `time` at the inner edge
  int enableDebug;
  int debugMode;
};

in vec3 objPos;

// Per-ring random numbers come from an integer hash of the seed's bits, not
// from `noise()`. `noise()` is `fract(sin(x) * 4137.3)`: a change in the last
// bit of `sin(x)` moves the result anywhere in 0..1. An expression that only
// reads uniforms (the seed) can be folded by the driver, and it was not
// evaluated the same way on every draw: with identical uniforms, vertices,
// pipeline and destination, the gaps jumped between two layouts on random
// frames (BenchmarkPhases on wgpu, Vulkan and DX12; RMSE 11 to 17). Integer
// arithmetic is exact, so these values are the same however they are
// evaluated. The lattice noises below hash integer cells the same way, which
// also keeps them free of the banding `sin` shows at large arguments.
uint ringHash(uint x) {
    x ^= x >> 16u;
    x *= 0x7feb352du;
    x ^= x >> 15u;
    x *= 0x846ca68bu;
    x ^= x >> 16u;
    return x;
}

float toUnit(uint h) {
    return float(h >> 8u) * (1.0 / 16777216.0);
}

// A number in [0, 1) for (index, channel) of this ring, exact in float.
float ringRandom(int index, int channel) {
    return toUnit(ringHash(floatBitsToUint(seed) ^ ringHash(uint(index * 8 + channel) + 0x9e3779b9u)));
}

float hash1(int i, uint salt) {
    return toUnit(ringHash(uint(i) ^ salt));
}

float hash2(int i, int j, uint salt) {
    return toUnit(ringHash((uint(i) * 0x8da6b343u) ^ ringHash(uint(j) ^ salt)));
}

// Smooth 1D value noise on integer cells.
float bandNoise(float x, uint salt) {
    float fi = floor(x);
    float f = x - fi;
    f = f * f * (3.0 - 2.0 * f);
    int i = int(fi);
    return mix(hash1(i, salt), hash1(i + 1, salt), f);
}

// 1 inside [c - hw, c + hw], edges softened by aa (a band narrower than a pixel
// fades instead of aliasing).
float band(float x, float c, float hw, float aa) {
    return smoothstep(c - hw - aa, c - hw + aa, x) * (1.0 - smoothstep(c + hw - aa, c + hw + aa, x));
}

// Fractal radial structure in [0, 1]; dr is the pixel footprint in x.
float radialFbm(float x, float dr, uint salt) {
    float a = 0.0, tw = 0.0, w = 1.0, f = 14.0;
    for (int k = 0; k < 9; k++) {
        float fade = 1.0 - smoothstep(0.2, 0.6, f * dr);
        a += w * mix(0.5, bandNoise(x * f, salt + uint(k) * 0x9e3779b9u), fade);
        tw += w;
        w *= 0.86;
        f *= 2.07;
    }
    return a / tw;
}

// Optical depth (perpendicular to the plane) at x = normalized radius.
float opticalDepth(float x, float dr, uint salt, out float fine) {
    float aa = max(dr, 1e-4);

    // Broad zones of different density; the inner part thins out.
    float zone = smoothstep(0.1, 0.9, bandNoise(x * 3.0 + 7.0, salt ^ 0x51u));
    float tau = mix(0.06, 1.0, zone) * mix(0.1, 1.0, smoothstep(0.0, 0.3, x));

    // Fine ringlets, log-normal around the zone's depth.
    fine = radialFbm(x, dr, salt);
    tau *= exp(4.5 * (fine - 0.5));

    // Main division, with a narrow ringlet inside it.
    float g0 = 0.52 + 0.22 * ringRandom(0, 3);
    float gw = 0.012 + 0.014 * ringRandom(0, 4);
    float division = band(x, g0, gw, aa);
    tau *= 1.0 - 0.96 * division;
    tau += 0.3 * band(x, g0 + gw * (ringRandom(0, 5) - 0.5), 0.0012, aa);

    // Narrow gaps.
    for (int i = 0; i < 10; i++) {
        float c = 0.08 + 0.82 * ringRandom(i + 1, 0);
        float hw = 0.001 + 0.004 * ringRandom(i + 1, 1);
        float depth = 0.5 + 0.48 * ringRandom(i + 1, 2);
        tau *= 1.0 - depth * band(x, c, hw, aa);
    }

    // A sharp outer edge, a gap, a narrow outer ringlet, and a soft inner edge.
    float edge = 0.92 + 0.02 * ringRandom(0, 6);
    tau *= 1.0 - smoothstep(edge - aa, edge + aa, x);
    tau += 0.45 * band(x, edge + 0.035, 0.0035, aa);
    tau *= smoothstep(0.0, 0.05, x) * (1.0 - smoothstep(0.985, 1.0, x));
    return tau;
}

// Clumps along the orbit in [0, 1]: rows of cells (M across the ring), each row
// turning at its own speed, N cells round the circle so the pattern wraps
// without a seam. Rows are rotated rigidly and blended, so the shear between
// them never turns a cell into sub-pixel streaks.
float clumps(vec2 p, float M, float N, uint salt) {
    float r = length(p);
    float x = (r - rMin) / (rMax - rMin);
    float ang = atan(p.y, p.x);
    float v = x * M;
    float jf = floor(v);
    float fv = v - jf;
    fv = fv * fv * (3.0 - 2.0 * fv);
    int n = int(N);
    float rows[2];
    for (int k = 0; k < 2; k++) {
        float rowR = mix(rMin, rMax, (jf + float(k) + 0.5) / M);
        float spin = mod(time * rotationSpeed * pow(rMin / max(rowR, 1e-3), 1.5), TAU);
        float u = (ang + spin) / TAU * N + 0.3 * v;   // cells lean against the orbit
        float fi = floor(u);
        float fu = u - fi;
        fu = fu * fu * (3.0 - 2.0 * fu);
        int i0 = ((int(fi) % n) + n) % n;
        int i1 = (i0 + 1) % n;
        int j = int(jf) + k;
        rows[k] = mix(hash2(i0, j, salt), hash2(i1, j, salt), fu);
    }
    return mix(rows[0], rows[1], fv);
}

// Henyey-Greenstein, scaled so the isotropic phase is 1.
float hg(float g, float c) {
    return (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5);
}

void main() {
    uint salt = ringHash(floatBitsToUint(seed) ^ 0x2545f491u);
    vec2 p = objPos.xz;
    float r = length(p);
    float width = rMax - rMin;
    float x = (r - rMin) / width;

    // Pixel footprint in object units (from a continuous position, not the angle,
    // which jumps across the -x axis).
    vec3 dp = fwidth(objPos);
    float pix = max(max(dp.x, dp.z), 1e-6);
    float dr = pix / width;

    // --- Optical depth ---
    float fine;
    float tau = opticalDepth(x, dr, salt, fine);

    // Clumps: fine cells and a coarser azimuthal variation, faded out where a
    // cell is smaller than a pixel.
    float rMid = 0.5 * (rMin + rMax);
    const float M1 = 1100.0;
    const float M2 = 90.0;
    float N1 = max(16.0, floor(TAU * rMid * M1 / (5.0 * width)));
    float N2 = max(8.0, floor(TAU * rMid * M2 / (8.0 * width)));
    float cell1 = width / M1;
    float fade1 = 1.0 - smoothstep(0.35, 1.2, pix / cell1);
    float fade2 = 1.0 - smoothstep(0.35, 1.2, pix * M2 / width);
    float c1 = 0.6 * clumps(p, M1, N1, salt ^ 0x1234567u)
             + 0.4 * clumps(p, M1 * 2.0, N1 * 2.0, salt ^ 0x3456789u);
    float c2 = clumps(p, M2, N2, salt ^ 0x7654321u);
    tau *= mix(1.0, 0.45 + 1.1 * c1, fade1) * mix(1.0, 0.8 + 0.4 * c2, fade2);

    // --- Directions in object space (the ring plane's normal is +y) ---
    // mWorld is a rotation and a uniform scale, so its transpose maps directions back.
    mat3 toObj = transpose(mat3(mWorld));
    vec3 L = normalize(toObj * starDir);
    vec3 toEye = eye - pos;
    float viewDist = length(toEye);
    vec3 V = normalize(toObj * toEye);
    // The layer has a thickness and light scatters more than once inside it, so a
    // sun grazing the plane still lights it a little (an infinitely thin layer
    // would go black at equinox, which most rings near a planet's equator are).
    float aL = sqrt(L.y * L.y + 0.2 * 0.2);
    float aV = max(abs(V.y), 0.02);

    // --- Coverage: a slanted view crosses more of the layer ---
    float perspectiveFade = clamp(1.0 - viewDist / 1e5, 0.0, 1.0);
    float coverage = 1.0 - exp(-tau / aV);
    float alpha = coverage * perspectiveFade;

    // --- Clumps shading their neighbours away from the sun ---
    // The cell a sun ray crosses on its way down to this point, a clump's
    // height above the plane and the sun's slant apart.
    float selfShadow = 1.0;
    vec2 Lp = L.xz;
    float lpLen = length(Lp);
    if (lpLen > 1e-4 && fade1 > 0.0) {
        float reach = min(0.6 * cell1 * lpLen / aL, 4.0 * cell1);
        float cq = clumps(p + Lp / lpLen * reach, M1, N1, salt ^ 0x1234567u);
        selfShadow = 1.0 - 0.5 * fade1 * smoothstep(0.5, 0.85, cq);
    }

    // --- Planet shadow: the ray toward the sun against the planet ---
    float shadow = 1.0;
    vec3 shadowTint = vec3(1.0);
    if (planetRadius > 0.0) {
        float t = dot(-objPos, L);
        if (t > 0.0) {
            float d = length(objPos + L * t);
            float pen = planetRadius * 0.02 + t * 0.012;   // the sun's disc seen past the limb
            shadow = smoothstep(planetRadius - pen, planetRadius + pen, d);
            // Light grazing the limb crosses the atmosphere and reddens.
            shadowTint = mix(vec3(1.0, 0.5, 0.3), vec3(1.0), smoothstep(0.0, 1.0, shadow));
        }
    }

    // --- Single scattering through the layer ---
    // Lit side: reflected.
    float Sr = aL / (aL + aV) * (1.0 - exp(-tau * (1.0 / aL + 1.0 / aV)));
    // Unlit side: transmitted; thin parts glow, dense parts stay dark.
    float dmu = aV - aL;
    float St = abs(dmu) < 1e-3 ? (tau / aL) * exp(-tau / aL)
                               : aL / dmu * (exp(-tau / aV) - exp(-tau / aL));
    // Which side the eye is on, blended where the sun crosses the plane.
    float S = mix(St, Sr, smoothstep(-0.08, 0.08, L.y * sign(V.y)));

    // Phase: rocks scatter back toward the sun, dust (more of it where the ring
    // is thin) scatters forward.
    float cosT = dot(-L, V);
    float dust = mix(0.1, 0.8, exp(-2.5 * tau));
    float phase = min(mix(hg(-0.3, cosT), hg(0.7, cosT), dust), 8.0);

    // --- Albedo: icy to dusty per ring, denser parts warmer ---
    vec3 icy = vec3(0.88, 0.86, 0.82);
    vec3 dusty = vec3(0.80, 0.66, 0.50);
    float warm = ringRandom(0, 7) + 0.4 * (bandNoise(x * 7.0, salt ^ 0xabcdefu) - 0.5)
               + 0.12 * log(tau + 0.05);
    vec3 albedo = mix(icy, dusty, clamp(warm, 0.0, 1.0)) * (0.6 + 0.8 * fine);

    // --- Planetshine: the planet's lit fraction seen from here ---
    float planetshine = 0.0;
    if (planetRadius > 0.0) {
        float lit = 0.5 + 0.5 * dot(objPos / max(length(objPos), 1e-3), L);
        float solid = planetRadius / max(length(objPos), planetRadius);
        planetshine = 0.3 * solid * solid * lit * lit;
    }

    const float sunIntensity = 1.3;
    vec3 radiance = albedo * (sunIntensity * phase * S * selfShadow * shadow * shadowTint
                              + (planetshine + 0.02) * coverage);
    vec3 color = radiance / max(coverage, 1e-3);

    setAlbedo(color);
    setAlpha(clamp(alpha, 0.0, 1.0));
    setNormal(normalize(normal));
    setDepth();
    setMaterial(Material_NoShade);
}
