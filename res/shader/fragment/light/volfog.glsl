#include fragment
#include gamma
#include math
#include space_fog

/* -- Volumetric space fog ---------------------------------------------------------
   The raymarched part of the space fog (include/space_fog.glsl), per pixel at the
   downsampled resolution; the composite upsamples it.

   - the medium: spaceFogDensity, thicker and thinner with nebula wisps (three
     octaves of 3D value noise in world space, so they stay put as the camera
     flies through; the lattice offsets come from the CPU in double precision).
   - out.a: the transmittance from the eye to the surface. The composite fades
     the surface by it toward the blurred backdrop behind (spaceBackdropHaze).
   - out.rgb: sunlight scattered by the medium toward the eye (forward phase
     function: bright toward the star, dim away from it), tinted by the nebula,
     shadowed by planets and moons (light shafts). The
     backdrop keeps transmittance 1 (it is the nebula), but gets the glow over
     `maxDistance`, so the shafts show against it.

   18 steps spread quadratically (finer near the eye), jittered per pixel.
----------------------------------------------------------------------------- */

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;        // toward the star
    float wispContrast;   // how much the wisps thicken/thin the medium (0..1)
    vec3 lightColor;
    float glow;           // strength of the sun's glow in the medium
    vec4 cellScale;       // world units per noise cell, per octave (x, y, z)
    vec4 cellBase[3];     // per octave: the integer cell the eye is in (xyz)
    vec4 eyeFrac[3];      // per octave: the eye's position inside that cell, in cells
    vec4 occluders[8];    // camera-relative centre, radius
    int occluderCount;
    float maxDistance;    // how far the glow is gathered in front of the backdrop
};

#group 3
uniform sampler2D texDepth;

// One integer hash of the cell's combined key.
float latticeValue(ivec3 c, uint salt) {
    uint x = (uint(c.x) * 73856093u) ^ (uint(c.y) * 19349663u) ^ (uint(c.z) * 83492791u) ^ salt;
    x ^= x >> 16u;
    x *= 0x7feb352du;
    x ^= x >> 15u;
    x *= 0x846ca68bu;
    x ^= x >> 16u;
    return float(x >> 8u) * (1.0 / 16777216.0);
}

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

// The medium's density relative to spaceFogDensity at camera-relative p (mean 1).
float medium(vec3 p, bool fine) {
    float n = 0.5 * valueNoise3(ivec3(cellBase[0].xyz), eyeFrac[0].xyz + p / cellScale.x, 0x51a3u)
            + 0.3 * valueNoise3(ivec3(cellBase[1].xyz), eyeFrac[1].xyz + p / cellScale.y, 0x9e37u)
            + 0.2 * (fine ? valueNoise3(ivec3(cellBase[2].xyz), eyeFrac[2].xyz + p / cellScale.z, 0x2c1bu) : 0.5);
    // Sharpen round the mean, so wisps have edges rather than a uniform mottle.
    float w = smoothstep(0.3, 0.7, n);
    return 1.0 + wispContrast * (2.0 * w - 1.0);
}

// The bodies whose shadow this pixel's ray can pass through (bit i: occluder i).
int shadowMask(vec3 V, float dist) {
    int mask = 0;
    for (int i = 0; i < 8; i++) {
        if (i >= occluderCount) break;
        vec3 c = occluders[i].xyz;
        float R = occluders[i].w;
        vec3 A = -lightDir;
        float b = dot(V, A);
        float d = dot(V, -c), e = dot(A, -c);
        float den = 1.0 - b * b;
        float tRay = den > 1e-6 ? clamp((b * e - d) / den, 0.0, dist) : 0.0;
        float sAxis = max(dot(V * tRay - c, A), 0.0);
        float gap = length(V * tRay - (c + A * sAxis));
        if (gap < R * 1.07 + sAxis * 0.012) mask |= 1 << i;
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

void main() {
    vec3 V = normalize(worldDir);
    // One full-res depth, not a filtered one: at a silhouette a blend of the
    // object's depth and the sky's is neither. The composite reads the same
    // pixel for this texel (fogDepthPixel) to upsample it.
    float depth = texelFetch(texDepth, fogDepthPixel(uv, textureSize(texDepth, 0)), 0).x;
    bool backdrop = depth <= 0.0 || depth >= 0.5 * farPlane;
    float dist = backdrop ? maxDistance : depth;

    float jitter = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));

    // Sunlight scattered by the medium: Henyey-Greenstein, forward (g 0.6): about
    // 10x looking toward the star, 1x at 60 degrees, 0.4x sideways, 0.16x away,
    // tinted by the nebula round the star.
    float c = dot(V, lightDir);
    const float g = 0.6;
    // A quarter of it isotropic: the haze is sunlit from every angle, not only
    // looking toward the star.
    float lobe = 0.75 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5) + 0.25;
    vec3 neb = linear(textureLod(envMap, lightDir, spaceHazeLod + 1.0).xyz);
    float lum = dot(neb, vec3(0.2126, 0.7152, 0.0722));
    vec3 tint = lum > 1e-5 ? mix(vec3(1.0), min(neb / lum, vec3(3.0)), 0.95) : vec3(1.0);
    vec3 glowLight = lightColor * tint * (glow * lobe);

    int mask = shadowMask(V, dist);
    const int STEPS = 18;
    float T = 1.0;
    vec3 scat = vec3(0.0);
    float tPrev = 0.0;
    for (int i = 0; i <= STEPS; i++) {
        float s = min((float(i) + jitter) / float(STEPS), 1.0);
        float t = dist * s * s;
        float dt = t - tPrev;
        tPrev = t;
        vec3 p = V * t;
        float a = 1.0 - exp(-spaceFogDensity * medium(p, i < STEPS / 2) * dt);
        float vis = mask != 0 ? sunVisibility(p, mask) : 1.0;
        scat += T * a * vis;
        T *= 1.0 - a;
    }
    outColor = vec4(glowLight * scat, backdrop ? 1.0 : max(T, 1.0 - spaceFogMax));
}
