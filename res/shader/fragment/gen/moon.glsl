#include fragment
#include math
#include noise

#group 2
layout(std140) uniform Params {
    vec4 genLook;   // face data written by TexGen.Cube (must stay the first three members)
    vec4 genUp;
    vec4 genSize;   // x = face size in pixels
    float seed;
    float craterDensity;     // 0.0 - 1.0: sparse → dense
    float craterSharpness;   // 0.0 - 1.0: soft → sharp craters
    float mountainHeight;    // 0.0 - 1.0: flat → tall highlands
    float mountainScale;     // 0.0 - 1.0: broad → fine mountain features
    float mariaAmount;       // 0.0 - 1.0: no maria → strong maria
    float brightRayStrength; // 0.0 - 1.0: no rays → strong bright rays
};

#include texcube

mat3 randomRotation(float s) {
    float a = fract(s * 0.0183) * 6.28318;
    float b = fract(s * 0.0271) * 6.28318;
    float c = fract(s * 0.0419) * 6.28318;
    float ca = cos(a), sa = sin(a);
    float cb = cos(b), sb = sin(b);
    float cc = cos(c), sc = sin(c);
    return mat3(
        cb * cc,          -cb * sc,         sb,
        sa * sb * cc + ca * sc,  sa * sb * sc - ca * cc,  -sa * cb,
        -ca * sb * cc + sa * sc, -ca * sb * sc - sa * cc,  ca * cb
    );
}

float genCraters(vec3 p, float density) {
    p = randomRotation(seed) * p;

    float result = 0.0;
    float amp = 1.0;
    float totalAmp = 0.0;
    float scale = mix(1.0, 4.0, density);  // Density controls base frequency

    for (int i = 0; i < 6; ++i) {
        vec3 sp = p * scale;
        vec3 cell = floor(sp + 0.5);
        vec3 frac = sp - cell;

        float sharpnessFactor = mix(1.0, 2.8, craterSharpness);
        float rimStrength = mix(0.2, 0.6, craterSharpness);
        float octaveCrater = 0.0;

        for (int zo = -1; zo <= 1; ++zo)
        for (int yo = -1; yo <= 1; ++yo)
        for (int xo = -1; xo <= 1; ++xo) {
            vec3 neighbor = cell + vec3(xo, yo, zo);
            float h = dot(neighbor, vec3(12.9898, 78.233, 45.164)) + seed + float(i)*113.7;
            vec3 offset = fract(sin(h) * vec3(4372.137, 8371.377, 1890.643)) * 0.7 - 0.35;
            vec3 fp = offset + vec3(xo, yo, zo);
            float dist2 = dot(frac - fp, frac - fp);

            float hash = fract(sin(dot(neighbor, vec3(12.9898, 78.233, 45.164))) * 43758.5453);
            // Max radius 0.55 is well within the 3x3x3 reach (2.0 - 0.35 - 0.5 = 1.15)
            float radius = mix(0.2, 0.55, hash);
            if (dist2 < radius * radius) {
                float depth = mix(0.5, 1.2, hash);
                float d = sqrt(dist2) / radius;

                // Sharpness controls falloff and rim
                float shape = pow(smoothstep(1.0, 0.0, d), sharpnessFactor);
                float crater = shape * depth;

                float rim = smoothstep(0.7, 0.9, d) - smoothstep(0.9, 1.0, d);
                crater -= rim * rimStrength * depth;

                octaveCrater += crater;
            }
        }

        result += amp * octaveCrater;
        totalAmp += amp;
        amp *= 0.58;
        scale *= 2.05;
    }
    return result / totalAmp;
}

float genBrightRays(vec3 p) {
    p = randomRotation(seed + 51.9) * p * 0.6;

    float brightness = 0.0;
    float amp = 1.0;

    for (int i = 0; i < 5; ++i) {
        vec3 sp = p * (0.8 + float(i)*0.4);
        vec3 cell = floor(sp + 0.5);
        vec3 frac = sp - cell;

        for (int zo = -1; zo <= 1; ++zo)
        for (int yo = -1; yo <= 1; ++yo)
        for (int xo = -1; xo <= 1; ++xo) {
            vec3 neighbor = cell + vec3(xo, yo, zo);
            float hash = fract(sin(dot(neighbor, vec3(12.9898, 78.233, 45.164))) * 43758.5453);
            if (hash > 0.8) {
                float h = dot(neighbor, vec3(12.9898, 78.233, 45.164)) + seed + 97.3;
                vec3 offset = fract(sin(h) * vec3(4372.137, 8371.377, 1890.643)) * 0.6 - 0.3;
                vec3 fp = offset + vec3(xo, yo, zo);
                float dist2 = dot(frac - fp, frac - fp);

                // Keep ray radius strictly below the 3x3x3 neighbor reach (2.0 - 0.3 - 0.5 = 1.2)
                float radius = mix(0.45, 1.15, sqrt((hash - 0.8) / 0.2));
                if (dist2 < radius * radius) {
                    float d = sqrt(dist2) / radius;
                    float ray = pow(smoothstep(1.0, 0.0, d), 0.4);
                    brightness += amp * ray * (hash - 0.8) * 8.0;
                }
            }
        }
        amp *= 0.6;
    }
    return saturate(brightness) * brightRayStrength;
}

float genMariaMask(vec3 p) {
    p = randomRotation(seed + 9.7) * p;
    float m = 0.0;
    m += smoothstep(0.4, 0.7, fCellNoise(p * 0.7, seed + 15.0, 2, 1.5)) * 0.7;
    m += smoothstep(0.3, 0.8, fCellNoise(p * 1.1, seed + 18.0, 1, 1.0)) * 0.3;
    return saturate(m);
}

float genFineDetail(vec3 p) {
    p = randomRotation(seed + 23.1) * p;
    float n = 0.0;
    float w = 1.0;
    for (int i = 0; i < 4; ++i) {
        n += w * smoothNoise(p * (25.0 + float(i)*12.0));
        w *= 0.5;
    }
    return n * 0.06;
}

void main() {
    vec3 p = cubeMapDir(uv);

    float maria = genMariaMask(p) * mariaAmount;
    float craters = genCraters(p, craterDensity);
    float brightRays = genBrightRays(p);
    float fine = genFineDetail(p);

    // mountainScale: 0.0 = very broad (0.4), 1.0 = finer (2.0)
    float mScale = mix(0.4, 2.0, mountainScale);
    float mountains = fCellNoise(randomRotation(seed + 11.7) * p * mScale, seed + 30.0, 5, 1.8) * mountainHeight * 0.6;
    float height = saturate(0.5 + (craters * (1.0 - maria * 0.6)) * 0.5 + mountains * 0.3 + fine);

    float variation = 0.5 + 0.12 * (fCellNoise(randomRotation(seed + 17.4) * p * 3.0, seed + 40.0, 4, 1.6) - 0.5);
    variation = mix(variation, variation * 0.6 - 0.05, maria);
    float color = saturate(variation + fine + brightRays * 0.4);

    float roughness = saturate(0.78 - craters * 0.12 + fine * 0.15 - brightRays * 0.08);

    outColor = vec4(height, color, roughness, 0.0);
}