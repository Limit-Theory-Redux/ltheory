#include fragment
#include gamma
#include math
#include space_fog
#include lattice_noise

/* -- Ion storms ------------------------------------------------------------------
   Up to four spheres of dense, billowing cloud (Modules/Weather), marched per
   pixel at the downsampled resolution after everything is drawn; light/
   storm_apply puts them over the picture. Each storm is marched on its own
   between where the ray enters it and where it leaves it or meets the scene
   (14 steps; 22 from inside, finer near the eye). The cloud's thick lumps glow
   in its own colour while the thin gas between them stays dark, pockets of
   charge glow in the lightning's colour, it is lit by the star on its sunward
   side (one probe toward the star), and its lightning lights it round the last
   strike. The haze between the eye and a storm veils it.

   out.rgb: the storms' light; out.a: how much of what lies behind them shows.
----------------------------------------------------------------------------- */

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;        // toward the star
    float time;           // seconds (wrapped): the clouds' churn
    vec3 lightColor;
    int stormCount;
    vec4 storms[4];       // camera-relative centre, radius
    vec4 stormLook[4];    // x optical depth across the middle (strength in), y seed, z the flash (0..1)
    vec4 stormStrike[4];  // camera-relative point of the last strike, w the flash's reach
    vec4 stormTint;       // rgb the clouds' own glow
    vec4 lightningColor;  // rgb
};

#group 3
uniform sampler2D texDepth;

// The cloud at q (the storm's own space: the unit sphere), 0..1: big lumps folded by finer ones,
// churning, thinning out to the edge, torn into wisps at the finest scale.
float stormCloud(vec3 q, float seed) {
    float r2 = dot(q, q);
    if (r2 >= 1.0) return 0.0;
    vec3 drift = vec3(0.07, 0.03, -0.05) * time;
    vec3 w = q * 2.0 + drift + seed;
    w += 0.35 * vec3(valueNoise3(ivec3(0), q * 3.1 + seed, 0x1f2bu),
                     valueNoise3(ivec3(0), q * 3.1 + seed + 17.0, 0x5e61u),
                     valueNoise3(ivec3(0), q * 3.1 + seed + 31.0, 0x2d47u));
    float n = 0.5 * valueNoise3(ivec3(0), w, 0x7a11u)
            + 0.28 * valueNoise3(ivec3(0), w * 2.7 - drift, 0x3c5du)
            + 0.12 * valueNoise3(ivec3(0), w * 7.3, 0x6b83u)
            + 0.10 * valueNoise3(ivec3(0), w * 19.0 + drift * 3.0, 0x4e2fu);
    float body = 1.0 - r2;
    float d = smoothstep(0.34, 0.6, n * (0.55 + 0.6 * body) + 0.22 * body) * smoothstep(0.0, 0.25, body);
    // Wisps: the lumps' edges eaten away in streaks.
    float wisp = valueNoise3(ivec3(0), w * vec3(31.0, 11.0, 31.0) + drift * 5.0, 0x51c3u);
    return d * mix(1.0, smoothstep(0.2, 0.7, wisp), 0.6 * (1.0 - d));
}

// Pockets of charge through the storm, 0..1: where the cloud glows in the lightning's colour.
float stormCharge(vec3 q, float seed) {
    return smoothstep(0.55, 0.8, valueNoise3(ivec3(0), q * 1.6 + seed + vec3(0.0, 0.02, 0.0) * time, 0x2a97u));
}

void main() {
    vec3 V = normalize(worldDir);
    float depth = texelFetch(texDepth, fogDepthPixel(uv, textureSize(texDepth, 0)), 0).x;
    bool backdrop = depth <= 0.0 || depth >= 0.5 * farPlane;
    float dist = backdrop ? 1e30 : depth;
    float jitter = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));

    vec3 light = vec3(0.0);
    float T = 1.0;
    for (int k = 0; k < 4; k++) {
        if (k >= stormCount) break;
        vec3 c = storms[k].xyz;
        float R = storms[k].w;
        float b = dot(V, c);
        float disc = b * b - (dot(c, c) - R * R);
        if (disc <= 0.0) continue;
        float h = sqrt(disc);
        float t0 = max(b - h, 0.0), t1 = min(b + h, dist);
        if (t1 <= t0) continue;
        bool inside = b - h < 0.0;
        float sigma = stormLook[k].x / (2.0 * R); // so `x` is the depth across the middle
        float seed = stormLook[k].y;
        float flash = stormLook[k].z;
        vec3 strike = stormStrike[k].xyz;
        float reach = stormStrike[k].w;
        float veil = max(exp(-spaceFogDensity * t0), 1.0 - spaceFogMax);
        const int MAX_STEPS = 22;
        int steps = inside ? MAX_STEPS : 14;
        float Ts = 1.0;
        vec3 Ls = vec3(0.0);
        float tPrev = t0;
        for (int i = 1; i <= MAX_STEPS; i++) {
            if (i > steps) break;
            float s = (float(i) - 1.0 + jitter) / float(steps);
            // From inside, finer near the eye, where the cloud's detail is seen.
            float t = t0 + (t1 - t0) * (inside ? s * s : s);
            float dt = t - tPrev;
            tPrev = t;
            vec3 p = V * t;
            float d = stormCloud((p - c) / R, seed);
            if (d <= 0.0) continue;
            float a = 1.0 - exp(-sigma * d * dt);
            vec3 sp = p - strike;
            float lit = flash * exp(-dot(sp, sp) / (reach * reach));
            // Two probes toward the star: the lump's own shade, and the lumps beyond it.
            float near = stormCloud((p + lightDir * 0.06 * R - c) / R, seed);
            float far = stormCloud((p + lightDir * 0.25 * R - c) / R, seed);
            float sun = exp(-sigma * (near * 0.06 + far * 0.19) * R);
            // Thick lumps glow and catch the star; the thin gas between them stays dark.
            float charge = stormCharge((p - c) / R, seed);
            vec3 own = mix(stormTint.rgb, lightningColor.rgb * 0.8, 0.6 * charge);
            vec3 glow = own * (0.03 + 1.2 * d * d * d) + lightColor * 0.18 * sun * d;
            Ls += Ts * a * (glow + lightningColor.rgb * (lit * 12.0 + flash * 0.5));
            Ts *= 1.0 - a;
        }
        light += T * veil * Ls;
        // What the haze would have veiled anyway is not hidden twice.
        T *= mix(1.0, Ts, veil);
    }
    outColor = vec4(light, T);
}
