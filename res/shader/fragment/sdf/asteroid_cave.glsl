#include fragment
#include math
#include noise

// `TexGen.Volume` writes the slice's origin, du and dv into the first three members.
// Evaluates a craggy procedural host asteroid over [-1, 1]^3 with a smooth-subtracted
// carved cave: flared tunnel mouth along -Z, bent or straight tunnel leg, central
// ellipsoid docking cavern, and optional vertical skylight/exhaust shaft.
#group 2
layout(std140) uniform Params {
    vec4 genOrigin;
    vec4 genDu;
    vec4 genDv;
    vec4 rockParams;    // x = seed, y = rockRadius (~0.82), z = roughness, w = strata
    vec4 tunnelA;       // xyz = mouth outer point, w = tunnel radius
    vec4 tunnelB;       // xyz = tunnel elbow / midpoint, w = mouth flare
    vec4 tunnelC;       // xyz = cavern entry point, w = wall roughness
    vec4 cavernCenter;  // xyz = cavern center, w = skylight shaft radius (0 = none)
    vec4 cavernRadii;   // xyz = cavern ellipsoid semi-axes, w = smooth blend k
};
#define origin genOrigin.xyz
#define du genDu.xyz
#define dv genDv.xyz

float smin(float a, float b, float k) {
    float h = clamp(0.5 + 0.5 * (b - a) / max(k, 1e-5), 0.0, 1.0);
    return mix(b, a, h) - k * h * (1.0 - h);
}

float smax(float a, float b, float k) {
    return -smin(-a, -b, k);
}

float sdCapsule(vec3 p, vec3 a, vec3 b, float r) {
    vec3 ab = b - a;
    float t = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);
    return length(p - a - ab * t) - r;
}

float sdEllipsoid(vec3 p, vec3 r) {
    float k0 = length(p / r);
    float k1 = length(p / (r * r));
    return k0 * (k0 - 1.0) / max(k1, 1e-6);
}

void main() {
    vec3 p = origin + du * uv.x + dv * uv.y;
    float seed = rockParams.x;
    float baseR = rockParams.y;
    float rough = rockParams.z;
    float strata = rockParams.w;

    // 1. Craggy, slightly oblate host asteroid with layered strata & surface noise
    vec3 q = p * vec3(0.96, 1.08, 0.92);
    float nBroad = fCellNoise(1.75 * q, seed, 5, 2.2);
    float nFine  = fCellNoise(4.20 * q + vec3(7.1, 3.3, 11.9), seed + 19.3, 3, 2.0);
    float d = length(q) - baseR * mix(0.74, 1.08, nBroad);
    d -= rough * (nFine - 0.5) * 0.14;

    // Subtle sedimentary/fracture strata ledges
    if (strata > 0.001) {
        float sx = (p.y * 5.5 + p.x * 1.4) + 0.35 * (nFine - 0.5);
        float sf = fract(sx);
        d += strata * (smoothstep(0.0, 0.15, sf) - sf) * 0.06;
    }

    // 2. Carved cave: tunnel legs + flared mouth + interior docking cavern + optional skylight shaft
    //    Evaluated in unwarped space so the interior stays guaranteed open and aligned with base modules;
    //    rock-wall noise only widens the tunnel, never blocks it.
    float tR = tunnelA.w;
    float wallNoise = tunnelC.w * (0.5 + 0.5 * fCellNoise(6.5 * p + vec3(2.3, 9.1, 4.7), seed + 53.7, 3, 2.0));
    float cut = -1e9; // > 0 inside the carved void

    // Outer flared mouth funnel (from z = -1.20 to tunnelB)
    float dLeg1 = sdCapsule(p, tunnelA.xyz, tunnelB.xyz, tR * (1.0 + wallNoise));
    // Extra flare near the outer mouth opening along -Z
    float mouthT = clamp((-p.z - 0.48) / 0.45, 0.0, 1.0);
    float flareR = tR + tunnelB.w * mouthT * mouthT;
    float dFlare = sdCapsule(p, tunnelA.xyz, tunnelB.xyz, flareR * (1.0 + wallNoise * 0.8));
    cut = max(cut, -min(dLeg1, dFlare));

    // Inner tunnel leg from elbow to central cavern
    float dLeg2 = sdCapsule(p, tunnelB.xyz, tunnelC.xyz, tR * 1.04 * (1.0 + wallNoise));
    cut = max(cut, -dLeg2);

    // Central ellipsoid docking cavern
    vec3 lp = p - cavernCenter.xyz;
    float cWiden = wallNoise * 0.55 * min(cavernRadii.x, min(cavernRadii.y, cavernRadii.z));
    float dCavern = sdEllipsoid(lp, cavernRadii.xyz) - cWiden;
    cut = max(cut, -dCavern);

    // Optional skylight / industrial vent shaft rising through the top (+Y) of the asteroid
    float shaftR = cavernCenter.w;
    if (shaftR > 0.005) {
        vec3 sTop = vec3(cavernCenter.x, 1.20, cavernCenter.z);
        float dShaft = sdCapsule(p, cavernCenter.xyz, sTop, shaftR * (1.0 + wallNoise * 0.7));
        cut = max(cut, -dShaft);
    }

    // Smooth-subtract the cave from the host asteroid
    d = smax(d, cut, max(cavernRadii.w, 0.015));

    outColor.x = d;
}
