#ifndef include_planet_ring
#define include_planet_ring

/* -- Planetary ring structure ---------------------------------------------------
   The radial optical depth of a planetary ring, shared by the ring's own shader
   (material/planetring) and the planet's (material/planet), whose surface lies
   in the ring's shadow: both see the same gaps and ringlets.

   Usage: #include planet_ring, then set `ringSeedBits = floatBitsToUint(seed)`
   (the ring's seed) before calling anything here.
     ringStructureSalt()            the salt of this ring's lattice noises
     opticalDepth(x, dr, salt, fine) vertical optical depth at normalized
                                     radius x (0 inner edge, 1 outer edge);
                                     dr is the footprint in x (finer octaves
                                     fade to their mean)

   Where its division and gaps lie are random numbers of the seed alone, some
   forty a call. A shader that looks a ring up many times over has them in its
   material instead (`PlanetMaterials.ringLayout`, the same numbers): it defines
   RING_LAYOUT and has `vec4 ringDivision` and `vec4 ringGaps[RING_GAPS]`.
----------------------------------------------------------------------------- */

#define RING_GAPS 10

uint ringSeedBits;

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
    return toUnit(ringHash(ringSeedBits ^ ringHash(uint(index * 8 + channel) + 0x9e3779b9u)));
}

#ifndef RING_LAYOUT
// The main division: its middle, its half width, how far off its middle its ringlet is (half
// widths), and where the ring's sharp outer edge is.
vec4 ringDivisionAt() {
    return vec4(0.52 + 0.22 * ringRandom(0, 3), 0.012 + 0.014 * ringRandom(0, 4),
                ringRandom(0, 5) - 0.5, 0.92 + 0.02 * ringRandom(0, 6));
}

// A narrow gap: its middle, its half width and how empty it is.
vec4 ringGapAt(int i) {
    return vec4(0.08 + 0.82 * ringRandom(i + 1, 0), 0.001 + 0.004 * ringRandom(i + 1, 1),
                0.5 + 0.48 * ringRandom(i + 1, 2), 0.0);
}
#define ringDivision ringDivisionAt()
#define ringGap(i) ringGapAt(i)
#else
#define ringGap(i) ringGaps[i]
#endif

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
        // Octaves finer than a pixel are their mean; not evaluated.
        float n = fade > 0.0 ? bandNoise(x * f, salt + uint(k) * 0x9e3779b9u) : 0.5;
        a += w * mix(0.5, n, fade);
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
    vec4 division = ringDivision;
    tau *= 1.0 - 0.96 * band(x, division.x, division.y, aa);
    tau += 0.3 * band(x, division.x + division.y * division.z, 0.0012, aa);

    // Narrow gaps.
    for (int i = 0; i < RING_GAPS; i++) {
        vec4 gap = ringGap(i);
        tau *= 1.0 - gap.z * band(x, gap.x, gap.y, aa);
    }

    // A sharp outer edge, a gap, a narrow outer ringlet, and a soft inner edge.
    float edge = division.w;
    tau *= 1.0 - smoothstep(edge - aa, edge + aa, x);
    tau += 0.45 * band(x, edge + 0.035, 0.0035, aa);
    tau *= smoothstep(0.0, 0.05, x) * (1.0 - smoothstep(0.985, 1.0, x));
    return tau;
}

uint ringStructureSalt() {
    return ringHash(ringSeedBits ^ 0x2545f491u);
}

#endif
