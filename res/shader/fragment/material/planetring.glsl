#include fragment
#include deferred
#include math
#include draw_block
#include space_fog
#include fog

/* -- Planetary ring --------------------------------------------------------------
   A flat annulus (Primitive.Ring, the ring plane is the object's xz plane with
   the planet at the object origin) shaded as a thin layer of particles:

     * The radial structure is an optical depth: broad zones, a fractal of fine
       ringlets, a main division with a ringlet in it, narrow gaps and a narrow
       outer ringlet. Octaves finer than a pixel fade to their mean, so the
       bands do not shimmer from far away.
     * A faint broad variation along the orbit at mid distances; no finer
       grain (it read as flakes): the belt's rocks are the grain up close.
     * The ring's class (RingOptics) scales the structure's optical depth: a
       dense ring's densest zones are some 3 (Saturn's B ring), a faint ring's
       1e-4..1e-2 (Neptune's rings, Saturn's dusty ones); its
       thinner zones and gaps are down to a twentieth of that.
     * Light: single scattering through the layer, I/F = albedo P/4 mu0/(mu0+mu)
       (1 - exp(-tau (1/mu0 + 1/mu))) on the lit side (reflected) and its
       transmitted counterpart from the other side, the planet's own convention
       (a Lambert surface is albedo mu0). Its particles' phase P (mean 1 over the
       sphere) is a Lambert sphere's for the rocks (bright with the sun behind the
       eye, dark looking toward it) and two Henyey-Greenstein lobes for the dust
       (a sharp forward one and a broad one: Hedman & Stark 2015), so a faint
       ring is near invisible but looking toward the sun through it. Dense rings
       scatter many times among their bright rocks: a near-Lambert term on the
       lit side, and a soft glow through middling parts on the unlit side.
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
     * From inside its thickness the disc fades out: the rocks and the space
       fog's dust are the ring there.
     * The space fog (include/fog.glsl) at the ring's own depth, as the
       composite puts it on opaque things: the ring sits in the same fog as
       its planet.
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
  float depthScale;     // its densest zones' optical depth (RingOptics: some 3 dense, 1e-4..1e-2 faint)
  float ringAlbedo;     // its particles' single-scattering albedo (RingOptics)
  int enableDebug;
  int debugMode;
  vec4 ringDivision;    // where its division and gaps lie (include/planet_ring)
  vec4 ringGaps[10];
};

in vec3 objPos;

#define RING_LAYOUT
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
    return (1.0 - g * g) / pow(max(1.0 + g * g - 2.0 * g * c, 1e-6), 1.5);
}

// A Lambert sphere's phase at phase angle acos(c) (0: the sun behind the eye), mean 1 over the sphere.
float lambertSphere(float c) {
    float a = acos(clamp(c, -1.0, 1.0));
    return 8.0 / (3.0 * PI) * (sin(a) + (PI - a) * c);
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
    float tau = opticalDepth(x, dr, salt, fine) * depthScale;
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
    // Seen from so far that its whole band is under a pixel across, it fades out (its light would be a
    // shimmering line); nearer it is drawn at its full light, however far.
    float perspectiveFade = 1.0 - smoothstep(0.5, 1.0, dr);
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

    // Phase, over 4 (the single-scattering I/F's): rocks scatter back toward the
    // sun, dust (all of a faint ring, more of a dense one where it is thin)
    // forward, sharply.
    float cosT = dot(-L, V);
    float dust = mix(0.05, 0.95, exp(-25.0 * tau));
    float dustPhase = 0.5 * hg(0.95, cosT) + 0.5 * hg(0.5, cosT);
    float phase = 0.25 * mix(lambertSphere(-cosT), dustPhase, dust);

    // --- Albedo: icy to dusty per ring, denser parts warmer, at the ring's own albedo ---
    vec3 icy = vec3(1.0, 0.94, 0.84);
    vec3 dusty = vec3(1.0, 0.75, 0.5);
    float warm = ringRandom(0, 7) + 0.4 * (bandNoise(x * 7.0, salt ^ 0xabcdefu) - 0.5)
               + 0.12 * log(tau + 0.05);
    vec3 albedo = ringAlbedo * mix(icy, dusty, clamp(warm, 0.0, 1.0)) * (0.6 + 0.8 * fine);
    float bright = dot(albedo, vec3(0.3, 0.59, 0.11));
    // Light among bright rocks scatters many times: near Lambert, about as much again as a bright layer's
    // single scattering, where the layer is dense from both the sun and the eye
    float multiple = bright * aL * (1.0 - exp(-tau / aL)) * (1.0 - exp(-tau / aV));

    // --- Planetshine: the planet's lit fraction seen from here ---
    float planetshine = 0.0;
    if (planetRadius > 0.0) {
        float lit = 0.5 + 0.5 * dot(objPos / max(length(objPos), 1e-3), L);
        float solid = planetRadius / max(length(objPos), planetRadius);
        planetshine = 0.3 * solid * solid * lit * lit;
    }

    // The star's light as the planet takes it (material/planet: 1.5 for the Sun's brightness), its own colour
    vec3 sunLight = ubo_starLight.xyz * shadow * shadowTint;
    vec3 sun = phase * sunLight;
    float litSide = smoothstep(-0.08, 0.08, L.y * sign(V.y));

    // A soft glow on the unlit side: light scattered many times inside the
    // layer comes through it diffusely (single scattering alone leaves a dense
    // band from behind near black). It is strongest where the band is of middle
    // density (thin parts let the light straight through, dense ones keep it),
    // and brighter looking toward the star, as dust scatters forward.
    const float ringGlow = 0.2;
    float unlit = 1.0 - litSide;
    float diffuseT = (1.0 - exp(-tau / aL)) * exp(-0.35 * tau / aL);
    float glowPhase = 0.6 + 0.8 * pow2(max(cosT, 0.0));
    vec3 glow = sunLight * (unlit * ringGlow * bright * diffuseT * glowPhase * coverage + litSide * multiple);
    // Ambient: planetshine, and the nebula's light on the face toward the eye,
    // lifted as on ships and rocks (light/global's ambientScale), so a dense
    // band seen from its unlit side is dark but not black.
    vec3 Nw = normalize(normal);
    if (dot(Nw, eye - pos) < 0.0) Nw = -Nw;
    vec3 ambient = vec3(planetshine) + 2.5 * skyBrightness * linear(textureLod(irMap, Nw, 8.0).xyz);
    vec3 color = albedo * (sun * S + glow + ambient * coverage) / max(coverage, 1e-3);
    float outAlpha = coverage;

    // --- Near: the ring as a volume ---
    float distObj = viewDist / max(drawScale.x, 1e-6);
    float volNear = 40.0 * thickness;
    float volW = thickness > 0.0 ? 1.0 - smoothstep(0.5 * volNear, volNear, distObj) : 0.0;
    // Through a ring this thin no part of it shades another: a volume adds up to the flat layer.
    volW *= smoothstep(0.02, 0.1, depthScale);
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
        float tauA = opticalDepth((length(qa.xz) - rMin) / width, dr, salt, fineIgnored) * depthScale;
        float tauB = opticalDepth((length(qb.xz) - rMin) / width, dr, salt, fineIgnored) * depthScale;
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
        vec3 volColor = albedo * (sun * scat + glow + ambient * volAlpha) / max(volAlpha, 1e-3);
        color = mix(color, volColor, volW);
        outAlpha = mix(outAlpha, volAlpha, volW);
    }
    // From inside the layer it is on every side of the eye, but only the rays to one side of its plane meet this
    // disc: half the view would have it, up to a hard line along the plane. It fades out there, and leaves the ring
    // to its rocks and its dust (light/fog_fill, light/fog_detail).
    float inside = thickness > 0.0
        ? 1.0 - smoothstep(0.0, 1.0, abs(objPos.y + V.y * distObj) / (0.5 * thickness)) : 0.0;
    float alpha = outAlpha * perspectiveFade * (1.0 - inside);

    // The same fog as the planet behind (the composite fogs opaque things)
    color = applyFog(color, pos);

    setAlbedo(color);
    setAlpha(clamp(alpha, 0.0, 1.0));
    setNormal(normalize(normal));
    setDepth();
    setMaterial(Material_NoShade);
}
