#include fragment
#include deferred
#include math
#include draw_block
#include space_fog

/* -- Planetary ring --------------------------------------------------------------
   A flat annulus (Primitive.Ring, the ring plane is the object's xz plane with
   the planet at the object origin) shaded as a thin layer of particles:

     * The radial structure is an optical depth: broad zones, a fractal of fine
       ringlets, a main division with a ringlet in it, narrow gaps and a narrow
       outer ringlet. Octaves finer than a pixel fade to their mean, so the
       bands do not shimmer from far away.
     * A faint broad variation along the orbit at mid distances; no finer
       grain (it read as flakes): the belt's rocks are the grain up close.
     * Light: single scattering through the layer, from the lit side (reflected)
       or seen from the other side (transmitted: thin parts glow, dense parts
       are dark), with a phase function where dusty thin parts scatter forward
       (bright when looking toward the sun through them).
     * The planet's shadow is a ray from the fragment toward the sun against the
       planet's sphere, with a penumbra that widens with the distance behind the
       planet and reddens like light through an atmosphere.
     * Planetshine: the planet's day side lights the ring a little; its night
       side does not.
     * Up close (within 40 thicknesses) the ring is a volume: the view ray is
       marched through the slab, with the same optical depth spread over a
       gaussian vertical profile, and sunlight
       attenuated by the column between each sample and the sun-side surface.
       Its single scattering integrates to the flat model's, so the switch
       between the two is not visible (the hybrid of Kitten Space Agency's
       rings, which match a cheap far model to a raymarched near one).
     * The space fog (include/space_fog.glsl) the composite puts on opaque
       things, so the ring sits in the same haze as its planet.
----------------------------------------------------------------------------- */

#define time (drawUser[0].x)      // ring rotation time (per draw)

#group 1
layout(std140) uniform MaterialParams {
  float rMin;           // inner radius (object units)
  float rMax;           // outer radius (object units)
  float planetRadius;   // planet radius (object units); 0: no planet shadow or planetshine
  float seed;
  float rotationSpeed;  // radians per unit of `time` at the inner edge
  float thickness;      // full thickness of the volume (object units); 0: always flat
  int enableDebug;
  int debugMode;
};

in vec3 objPos;

#include planet_ring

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
        float spin = rotationSpeed != 0.0
            ? mod(time * rotationSpeed * pow(rMin / max(rowR, 1e-3), 1.5), TAU) : 0.0;
        float u = (ang + spin) / TAU * N + 0.15 * v;  // cells lean a little against the orbit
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
    ringSeedBits = floatBitsToUint(seed);
    uint salt = ringStructureSalt();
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
    float tauRadial = tau;

    // A faint, broad variation along the orbit (no finer grain: a noise grain on
    // the band reads as flakes; the belt's rocks are the grain). Shown only while
    // a cell spans a few pixels, and not up close where the ring is a volume.
    float rMid = 0.5 * (rMin + rMax);
    const float M2 = 90.0;
    float N2 = max(8.0, floor(TAU * rMid * M2 / (8.0 * width)));
    float px2 = pix * M2 / width;
    float nearW = thickness > 0.0
        ? 1.0 - smoothstep(0.5, 1.0, length(eye - pos) / max(drawScale.x, 1e-6) / (60.0 * thickness))
        : 0.0;
    float fade2 = (1.0 - smoothstep(0.35, 1.2, px2)) * smoothstep(0.1, 0.3, px2) * (1.0 - nearW);
    float c2 = fade2 > 0.0 ? clumps(p, M2, N2, salt ^ 0x7654321u) : 0.5;
    float coarse = mix(1.0, 0.9 + 0.2 * c2, fade2);
    tau *= coarse;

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
    float phase = min(mix(hg(-0.3, cosT), hg(0.6, cosT), dust), 2.5);

    // --- Albedo: icy to dusty per ring, denser parts warmer ---
    vec3 icy = vec3(0.62, 0.58, 0.52);
    vec3 dusty = vec3(0.6, 0.45, 0.3);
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

    const float sunIntensity = 1.0;
    vec3 sunLight = sunIntensity * shadow * shadowTint * nebulaLightTint(normalize(starDir), spaceLightTint);
    vec3 sun = phase * sunLight;

    // A soft glow on the unlit side: light scattered many times inside the
    // layer comes through it diffusely (single scattering alone leaves a dense
    // band from behind near black). It is strongest where the band is of middle
    // density (thin parts let the light straight through, dense ones keep it),
    // and brighter looking toward the star, as dust scatters forward.
    const float ringGlow = 0.2;
    float unlit = 1.0 - smoothstep(-0.08, 0.08, L.y * sign(V.y));
    float diffuseT = (1.0 - exp(-tau / aL)) * exp(-0.35 * tau / aL);
    float glowPhase = 0.6 + 0.8 * pow2(max(cosT, 0.0));
    vec3 glow = sunLight * (unlit * ringGlow * diffuseT * glowPhase * coverage);
    // Ambient: planetshine, and the nebula's light on the face toward the eye,
    // lifted as on ships and rocks (light/global's ambientScale), so a dense
    // band seen from its unlit side is dark but not black.
    vec3 Nw = normalize(normal);
    if (dot(Nw, eye - pos) < 0.0) Nw = -Nw;
    vec3 ambient = vec3(planetshine) + 2.5 * linear(textureLod(irMap, Nw, 8.0).xyz);
    vec3 color = albedo * (sun * S + glow + ambient * coverage) / max(coverage, 1e-3);
    float outAlpha = coverage;

    // --- Near: the ring as a volume ---
    float distObj = viewDist / max(drawScale.x, 1e-6);
    float volNear = 40.0 * thickness;
    float volW = thickness > 0.0 ? 1.0 - smoothstep(0.5 * volNear, volNear, distObj) : 0.0;
    if (volW > 0.0) {
        vec3 e = objPos + V * distObj;     // the eye, in object space
        vec3 D = -V;
        float h = 0.5 * thickness;
        float sigma = 0.5 * h;             // gaussian profile, the slab is +-2 sigma
        float Dy = abs(D.y) > 1e-5 ? D.y : 1e-5;
        float ta = (-h - e.y) / Dy;
        float tb = (h - e.y) / Dy;
        float t0 = max(min(ta, tb), 0.0);
        float t1 = min(max(ta, tb), t0 + 30.0 * thickness);
        // The radial optical depth where the ray enters the slab, crosses the plane
        // and leaves it; between them it is interpolated.
        float fineIgnored;
        vec3 qa = e + D * t0;
        vec3 qb = e + D * t1;
        float tauA = opticalDepth((length(qa.xz) - rMin) / width, dr, salt, fineIgnored);
        float tauB = opticalDepth((length(qb.xz) - rMin) / width, dr, salt, fineIgnored);
        float tP = clamp(distObj, t0, t1);
        float sunSign = L.y >= 0.0 ? 1.0 : -1.0;

        const int STEPS = 8;
        float dt = (t1 - t0) / float(STEPS);
        float T = 1.0;
        float scat = 0.0;
        for (int i = 0; i < STEPS; i++) {
            float t = t0 + (float(i) + 0.5) * dt;
            vec3 q = e + D * t;
            float col = t < tP ? mix(tauA, tauRadial, (t - t0) / max(tP - t0, 1e-6))
                               : mix(tauRadial, tauB, (t - tP) / max(t1 - tP, 1e-6));
            col *= coarse;
            float z = q.y / sigma;
            float profile = exp(-0.5 * z * z) / (sigma * 2.5066 * 0.9545);
            float dtau = col * profile * dt;
            // The column between this point and the sun-side surface (gaussian CDF).
            float above = 0.5 - 0.5 * tanh(1.202 * z * sunSign * 0.70711);
            float Tsun = exp(-col * above / aL);
            float a = 1.0 - exp(-dtau);
            scat += T * a * Tsun;
            T *= 1.0 - a;
        }
        float volAlpha = 1.0 - T;
        vec3 volColor = albedo * (sun * scat + ambient * volAlpha) / max(volAlpha, 1e-3);
        color = mix(color, volColor, volW);
        outAlpha = mix(outAlpha, volAlpha, volW);
    }
    float alpha = outAlpha * perspectiveFade;

    // The same haze as the planet behind (the composite fogs opaque things),
    // and the sun's glow in it, which the backdrop round the ring has too.
    vec3 Vw = normalize(pos - eye);
    color = spaceFog(color, Vw, viewDist) + spaceFogGlow(Vw, viewDist);

    // The ring is a surface like any body: its depth in the same (logarithmic) encoding, or it
    // cuts into the bodies it passes in front of or behind.
    FRAGMENT_CORRECT_DEPTH;
    setAlbedo(color);
    setAlpha(clamp(alpha, 0.0, 1.0));
    setNormal(normalize(normal));
    setDepth();
    setMaterial(Material_NoShade);
}
