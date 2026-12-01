#include fragment
#include gamma
#include math
#include space_fog
#include star_shadow

/* -- Volumetric space fog ---------------------------------------------------------
   The raymarched part of the space fog (include/space_fog.glsl), per pixel at the
   downsampled resolution; the composite upsamples it.

   - the medium: spaceFogDensity, thicker and thinner with nebula wisps (three
     octaves of 3D value noise in world space, so they stay put as the camera
     flies through; the lattice offsets come from the CPU in double precision).
   - out.a: the transmittance from the eye to the surface. The composite fades
     the surface by it toward the haze's colour (spaceFogColor).
   - out.rgb: sunlight scattered by the medium toward the eye (forward phase
     function: bright toward the star, dim away from it), tinted by the nebula,
     shadowed by planets and moons (light shafts). The
     backdrop keeps transmittance 1 (it is the nebula), but gets the glow over
     `maxDistance`, so the shafts show against it.

   18 steps spread quadratically (finer near the eye), jittered per pixel.

   Near rings and belts a second march, through the star's shadow map, gathers
   the light scattered by the fields' dust (the haze is far too thin at this
   scale to show anything): laid out like the rocks (a triangle across the
   band, a gaussian across its plane; AsteroidBeltDataComponent:densityAt),
   `shaftDust` per world unit where densest. The shadow map
   (light/shadow_depth) decides what of it is lit: the rocks, ships and
   stations carve shafts into it, seen from any side. It scatters with a
   milder forward lobe than the haze, so looking toward the star doesn't
   drown the view.
----------------------------------------------------------------------------- */

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;        // toward the star
    float wispContrast;   // how much the wisps thicken/thin the medium (0..1)
    vec3 lightColor;
    float maxDistance;    // how far the glow is gathered in front of the backdrop
    vec4 cellScale;       // world units per noise cell, per octave (x, y, z)
    vec4 cellBase[3];     // per octave: the integer cell the eye is in (xyz)
    vec4 eyeFrac[3];      // per octave: the eye's position inside that cell, in cells
    vec4 occluders[8];    // camera-relative centre, radius
    int occluderCount;
    int blobCount;        // local nebula and dust clouds (NebulaCloudSystem)
    int blobSteps;        // samples through each blob a ray crosses
    float blobScatter;    // share of the star's light the dust scatters
    vec4 blobPos[16];     // camera-relative centre, w: signed density (< 0 carves)
    vec4 blobRadii[16];   // xyz radii, world units
    vec4 blobColor[16];   // the dust's tint
    float blobAmbient;    // share of the nebula's light it scatters
    float blobSelfShadow; // how dark its far side from the star gets
    float blobWisp;       // how much the noise breaks it into wisps (0..1)
    // The star's shadow map (RenderCoreSystem:starShadows; see star_shadow.glsl)
    vec4 shadowR;            // xyz: light-space axis across the light
    vec4 shadowU;            // xyz: the other one
    vec4 shadowF;            // xyz: along the light, toward the scene
    vec4 shadowCascades[3];  // x, y: centre along R, U; z: half extent; w: world units per texel
    vec4 shadowInfo;         // x: cascades (0: off), y: texels per cascade side, w: depth bias (texels)
    float shaftDust;         // optical depth per world unit of the fields' dust where densest
    int shaftSteps;          // samples of the march through it
    int dustFieldCount;      // rings and belts round the eye (AsteroidFieldSystem:dustFieldsNear)
    vec4 dustOrigin[2];      // camera-relative origin, w: the band's mid radius
    vec4 dustAxis[2];        // the plane's normal, w: half the band's width
};

#group 3
uniform sampler2D texDepth;
uniform sampler2D texShadow;    // light/shadow_depth: the casters' depth along the light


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

// --- Local nebula and dust clouds -------------------------------------------------
// Soft ellipsoids: (1 - r^2)^2 inside, r the distance in the blob's radii.
float blobProfile(int i, vec3 p) {
    vec3 q = (p - blobPos[i].xyz) / blobRadii[i].xyz;
    float r2 = dot(q, q);
    return r2 < 1.0 ? (1.0 - r2) * (1.0 - r2) : 0.0;
}

// What the carving blobs leave of the density at p.
float blobCarve(vec3 p) {
    float keep = 1.0;
    for (int j = 0; j < 16; j++) {
        if (j >= blobCount) break;
        if (blobPos[j].w < 0.0) keep *= 1.0 - min(1.0, -blobPos[j].w) * blobProfile(j, p);
    }
    return keep;
}

// Where a ray from o along d is inside blob i: (enter, leave), enter > leave if never.
vec2 blobInterval(int i, vec3 o, vec3 d) {
    vec3 r = blobRadii[i].xyz;
    vec3 oo = (o - blobPos[i].xyz) / r;
    vec3 dd = d / r;
    float a = dot(dd, dd), b = dot(oo, dd), c = dot(oo, oo) - 1.0;
    float disc = b * b - a * c;
    if (disc <= 0.0) return vec2(1.0, 0.0);
    float s = sqrt(disc);
    return vec2((-b - s) / a, (-b + s) / a);
}

// One octave of value noise at 1/k of the medium's finest cell, its lattice
// kept exact round the eye (the CPU's double-precision cell, subdivided).
float wispOctave(vec3 p, float k, uint salt) {
    ivec3 base = ivec3(cellBase[2].xyz) * int(k) + ivec3(floor(eyeFrac[2].xyz * k));
    vec3 frac = fract(eyeFrac[2].xyz * k);
    return valueNoise3(base, frac + p * k / cellScale.z, salt);
}

// Wisps: three octaves (a quarter, a tenth and a twenty-fifth of the medium's
// finest cell), the finer ones warped by the coarse one, sharpened: the blobs'
// smooth shells break into filaments, lanes and knots.
float blobWisps(vec3 p) {
    float n1 = wispOctave(p, 4.0, 0x7b1du);
    vec3 warp = vec3(n1 - 0.5) * (cellScale.z * 0.08);
    float n2 = wispOctave(p + warp, 10.0, 0x91a7u);
    float n3 = wispOctave(p + warp, 25.0, 0x3c5fu);
    float n = 0.5 * n1 + 0.33 * n2 + 0.17 * n3;
    float w = smoothstep(0.3, 0.7, n);
    return mix(1.0, 2.2 * w * w, blobWisp);
}

// The clouds along this pixel's ray up to `limit`: the light they scatter
// toward the eye (rgb) and what they let through (a). Each blob is marched
// through its own interval; the star's light reaching a sample is dimmed by
// the planets' shadows and by the blob's own dust toward the star.
vec4 marchBlobs(vec3 V, float limit, float jitter, vec3 sunLight, vec3 ambient) {
    vec3 scat = vec3(0.0);
    float T = 1.0;
    float g = 0.4;
    float c = dot(V, lightDir);
    float phase = 0.7 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5) + 0.3;
    int allOccluders = (1 << occluderCount) - 1;
    for (int i = 0; i < 16; i++) {
        if (i >= blobCount) break;
        float w = blobPos[i].w;
        if (w <= 0.0) continue;
        vec2 span = blobInterval(i, vec3(0.0), V);
        float t0 = max(span.x, 0.0), t1 = min(span.y, limit);
        if (t1 <= t0) continue;
        float dt = (t1 - t0) / float(blobSteps);
        for (int k = 0; k < 16; k++) {
            if (k >= blobSteps) break;
            vec3 p = V * (t0 + (float(k) + jitter) * dt);
            float dens = w * blobProfile(i, p);
            if (dens <= 1e-4) continue;
            dens *= blobCarve(p) * blobWisps(p);
            float a = 1.0 - exp(-spaceFogDensity * dens * dt);
            // dust toward the star, through this blob (its mean profile is a half)
            vec2 toSun = blobInterval(i, p, lightDir);
            // Light scattered many times inside the dust reaches deeper than the
            // direct beam: a third of it falls off four times slower.
            float tau = blobSelfShadow * spaceFogDensity * w * 0.5 * max(toSun.y, 0.0);
            float tSun = mix(exp(-tau), exp(-0.25 * tau), 0.35);
            float vis = occluderCount > 0 ? sunVisibility(p, allOccluders) : 1.0;
            vec3 light = sunLight * (blobScatter * phase * tSun * vis) + ambient * blobAmbient;
            scat += T * a * light * blobColor[i].rgb;
            T *= 1.0 - a;
        }
    }
    return vec4(scat, T);
}

// Whether the star's light reaches p past the casters of the shadow map (one
// tap of the finest cascade holding p: the march's jitter blurs it), and how
// far p is from the map's rim (the last cascade's edge: 1).
float shaftLight(vec3 p, out float rim) {
    float size = shadowInfo.y;
    int count = int(shadowInfo.x);
    vec3 ls = shadowLightSpace(p, shadowR.xyz, shadowU.xyz, shadowF.xyz);
    vec4 last = shadowCascades[count - 1];
    vec2 xl = (ls.xy - last.xy) / last.z;
    rim = max(abs(xl.x), abs(xl.y));
    for (int c = 0; c < 3; c++) {
        if (c >= count) break;
        vec2 xy = (ls.xy - shadowCascades[c].xy) / shadowCascades[c].z;
        if (max(abs(xy.x), abs(xy.y)) >= 0.97) continue;
        ivec2 t = ivec2(clamp(vec2(xy.x * 0.5 + 0.5, 0.5 - xy.y * 0.5) * size, vec2(0.0), vec2(size - 1.0)));
        t.x += c * int(size);
        float d = texelFetch(texShadow, t, 0).x;
        return ls.z - shadowInfo.w * shadowCascades[c].w <= d ? 1.0 : 0.0;
    }
    return 1.0;
}

// How dense the fields' dust is at p, 0..1 (the densest field's).
float fieldDust(vec3 p) {
    float best = 0.0;
    for (int i = 0; i < 2; i++) {
        if (i >= dustFieldCount) break;
        vec3 q = p - dustOrigin[i].xyz;
        vec3 n = dustAxis[i].xyz;
        float h = dot(q, n);
        float r = length(q - n * h);
        float halfW = dustAxis[i].w;
        float across = 1.0 - abs(r - dustOrigin[i].w) / halfW;
        if (across <= 0.0) continue;
        float sigma = 0.16 * halfW;
        best = max(best, across * exp(-0.5 * (h * h) / (sigma * sigma)));
    }
    return best;
}

// The march through the fields' dust, within the shadow map: the optical
// depth along V up to dist that sees the star.
float marchShafts(vec3 V, float dist, float jitter, int mask) {
    float reach = min(dist, 1.2 * shadowCascades[int(shadowInfo.x) - 1].z);
    float dt = reach / float(shaftSteps);
    float lit = 0.0;
    for (int i = 0; i < 64; i++) {
        if (i >= shaftSteps) break;
        vec3 p = V * ((float(i) + jitter) * dt);
        float dens = fieldDust(p);
        if (dens <= 0.0) continue;
        float rim;
        float vis = shaftLight(p, rim);
        if (mask != 0) vis *= sunVisibility(p, mask);
        lit += dens * mix(vis, 1.0, smoothstep(0.55, 0.95, rim));
    }
    return shaftDust * lit * dt;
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

    // Sunlight scattered by the medium (include/space_fog: spaceFogGlowLight)
    vec3 glowLight = spaceFogGlowLight(V, lightDir, lightColor);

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
    // The asteroid field's dust, lit past the shadow map's casters
    vec3 dust = vec3(0.0);
    if (shadowInfo.x > 0.0 && shaftDust > 0.0 && dustFieldCount > 0) {
        const float g = 0.3;  // Henyey-Greenstein, normalised to 1 on average
        float phase = (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * dot(V, lightDir), 1.5);
        vec3 sunLight = lightColor * nebulaLightTint(lightDir, spaceLightTint);
        dust = sunLight * phase * marchShafts(V, dist, jitter, mask);
    }
    // The local clouds in front of what this pixel sees (the backdrop: all of them)
    vec4 clouds = vec4(0.0, 0.0, 0.0, 1.0);
    if (blobCount > 0) {
        vec3 sunLight = lightColor * nebulaLightTint(lightDir, spaceLightTint);
        clouds = marchBlobs(V, backdrop ? 1e30 : depth, jitter, sunLight, spaceFogColor(V));
    }
    // Clouds and haze together: the clouds' light, and the haze's glow behind
    // them dimmed by them; the transmittance of both (the backdrop: the clouds').
    outColor = vec4(clouds.rgb + clouds.a * (glowLight * scat + dust),
                    clouds.a * (backdrop ? 1.0 : max(T, 1.0 - spaceFogMax)));
}
