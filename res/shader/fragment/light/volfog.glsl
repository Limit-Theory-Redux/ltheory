#include fragment
#include gamma
#include math

/* -- Volumetric space fog ---------------------------------------------------------
   The haze of the original Limit Theory as a participating medium, raymarched per
   pixel at a reduced resolution (the composite upsamples it):

   - density: a thin medium everywhere plus nebula wisps, a fractal of 3D value
     noise in world space, so the wisps stay where they are while the camera flies
     through them. The noise lattice is hashed from integer cells whose offsets the
     CPU computes in double precision (`cellBase`), so it stays exact far from the
     origin, where the camera-relative positions alone could not place it.
   - light: the star, through a phase function that scatters forward (the haze
     glows toward the sun), shadowed by planets and moons (analytic spheres), which
     gives the light shafts round a planet; plus the nebula's own light from the
     direction looked along (blurred irradiance map).
   - out: rgb the light scattered toward the eye, a the transmittance; the
     composite takes `scene * a + rgb`.

   The march is 18 steps, spread quadratically (finer near the eye, where detail
   shows), jittered per pixel and per frame against banding.
----------------------------------------------------------------------------- */

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;        // toward the star
    float density;        // extinction of the thin medium per world unit
    vec3 lightColor;
    float wispDensity;    // extra extinction inside the wisps, relative to `density`
    vec4 cellScale;       // world units per noise cell, per octave (x, y, z)
    vec4 cellBase[3];     // per octave: the integer cell the eye is in (xyz), w unused
    vec4 eyeFrac[3];      // per octave: the eye's position inside that cell, in cells
    vec4 occluders[8];    // camera-relative centre, radius
    int occluderCount;
    float maxDistance;    // how far the march goes for the backdrop
    float frame;          // jitter seed
};

#group 3
uniform sampler2D texDepth;

// One integer hash of the cell's combined key (not one per axis): the noise runs
// for every step of every pixel.
float latticeValue(ivec3 c, uint salt) {
    uint x = (uint(c.x) * 73856093u) ^ (uint(c.y) * 19349663u) ^ (uint(c.z) * 83492791u) ^ salt;
    x ^= x >> 16u;
    x *= 0x7feb352du;
    x ^= x >> 15u;
    x *= 0x846ca68bu;
    x ^= x >> 16u;
    return float(x >> 8u) * (1.0 / 16777216.0);
}

// Smooth value noise; `base` the integer cell offset, `q` the position from it in cells.
float valueNoise3(ivec3 base, vec3 q, uint salt) {
    vec3 fl = floor(q);
    vec3 f = q - fl;
    f = f * f * (3.0 - 2.0 * f);
    ivec3 c = base + ivec3(fl);
    float a = mix(latticeValue(c, salt),                   latticeValue(c + ivec3(1, 0, 0), salt), f.x);
    float b = mix(latticeValue(c + ivec3(0, 1, 0), salt),  latticeValue(c + ivec3(1, 1, 0), salt), f.x);
    float d = mix(latticeValue(c + ivec3(0, 0, 1), salt),  latticeValue(c + ivec3(1, 0, 1), salt), f.x);
    float e = mix(latticeValue(c + ivec3(0, 1, 1), salt),  latticeValue(c + ivec3(1, 1, 1), salt), f.x);
    return mix(mix(a, b, f.y), mix(d, e, f.y), f.z);
}

// The wisps at camera-relative p: 0 (clear) to 1 (thick). The finest octave only
// where it can show (`fine` 0 far away: its mean instead).
float wisps(vec3 p, bool fine) {
    float n = 0.0;
    n += 0.55 * valueNoise3(ivec3(cellBase[0].xyz), eyeFrac[0].xyz + p / cellScale.x, 0x51a3u);
    n += 0.30 * valueNoise3(ivec3(cellBase[1].xyz), eyeFrac[1].xyz + p / cellScale.y, 0x9e37u);
    n += 0.15 * (fine ? valueNoise3(ivec3(cellBase[2].xyz), eyeFrac[2].xyz + p / cellScale.z, 0x2c1bu) : 0.5);
    return smoothstep(0.42, 0.78, n);
}

// The bodies whose shadow this pixel's ray can pass through (bit i: occluder i),
// found once per pixel: the closest approach between the view ray and the
// body's shadow axis (from its centre away from the light) is within reach.
int shadowMask(vec3 V, float dist) {
    int mask = 0;
    for (int i = 0; i < 8; i++) {
        if (i >= occluderCount) break;
        vec3 c = occluders[i].xyz;
        float R = occluders[i].w;
        vec3 A = -lightDir;                       // the shadow axis
        vec3 w0 = -c;                             // ray origin (eye, 0) minus axis origin
        float b = dot(V, A);
        float d = dot(V, w0), e = dot(A, w0);
        float den = 1.0 - b * b;
        float tRay = den > 1e-6 ? clamp((b * e - d) / den, 0.0, dist) : 0.0;
        float sAxis = max(dot(V * tRay - c, A), 0.0);
        float gap = length(V * tRay - (c + A * sAxis));
        float reach = R * 1.05 + sAxis * 0.012 + R * 0.02;
        if (gap < reach) mask |= 1 << i;
    }
    return mask;
}

float sunVisibility(vec3 p, int mask) {
    float vis = 1.0;
    for (int i = 0; i < 8; i++) {
        if (i >= occluderCount) break;
        if ((mask & (1 << i)) == 0) continue;
        vec3 oc = occluders[i].xyz - p;
        float R = occluders[i].w;
        float t = dot(oc, lightDir);
        if (t <= 0.0) continue;
        float d = length(oc - lightDir * t);
        float pen = R * 0.02 + t * 0.012;
        vis *= smoothstep(R - pen, R + pen, d);
    }
    return vis;
}

// Henyey-Greenstein, scaled so the isotropic phase is 1.
float hgPhase(float g, float c) {
    return (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5);
}

void main() {
    vec3 V = normalize(worldDir);
    float depth = texture(texDepth, uv).x;
    bool backdrop = depth <= 0.0 || depth >= 0.5 * farPlane;
    float dist = backdrop ? maxDistance : min(depth, maxDistance);

    // Interleaved gradient noise, turned every frame.
    vec2 px = gl_FragCoord.xy + vec2(47.0, 17.0) * mod(frame, 64.0);
    float jitter = fract(52.9829189 * fract(dot(px, vec2(0.06711056, 0.00583715))));

    float cosT = dot(V, lightDir);
    float phase = mix(hgPhase(0.55, cosT), hgPhase(-0.2, cosT), 0.25);
    // The medium takes the nebula's colour: its hue tints the sunlight it
    // scatters, and its own light adds from the direction looked along.
    vec3 nebula = linear(textureLod(irMap, V, 6.0).xyz);
    float lum = dot(nebula, vec3(0.2126, 0.7152, 0.0722));
    vec3 tint = lum > 1e-5 ? min(nebula / lum, vec3(3.0)) : vec3(1.0);
    tint = mix(vec3(1.0), tint, 0.8);
    vec3 sunLight = lightColor * tint * 0.5;
    vec3 ambient = nebula * 1.5 + 0.004 * tint;

    int mask = shadowMask(V, dist);
    const int STEPS = 18;
    float T = 1.0;
    vec3 scat = vec3(0.0);
    float tPrev = 0.0;
    for (int i = 0; i < STEPS; i++) {
        float s = (float(i) + jitter) / float(STEPS);
        float t = dist * s * s;
        float dt = t - tPrev;
        tPrev = t;
        vec3 p = V * t;
        float sigma = density * (1.0 + wispDensity * wisps(p, i < STEPS / 2));
        float a = 1.0 - exp(-sigma * dt);
        vec3 inLight = sunLight * phase * (mask != 0 ? sunVisibility(p, mask) : 1.0) + ambient;
        scat += T * a * inLight;
        T *= 1.0 - a;
    }
    // The rest of the last step to the surface.
    {
        vec3 p = V * dist;
        float sigma = density * (1.0 + wispDensity * wisps(p, false));
        float a = 1.0 - exp(-sigma * (dist - tPrev));
        scat += T * a * (sunLight * phase * (mask != 0 ? sunVisibility(p, mask) : 1.0) + ambient);
        T *= 1.0 - a;
    }

    outColor = vec4(scat, T);
}
