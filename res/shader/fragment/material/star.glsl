#include fragment
#include deferred
#include math
#include gamma
#include planet_detail
#include draw_block

// Per-draw values of the group-2 draw block (see MaterialDefs.lua).
#define time (drawUser[0].x)
#define starTemp (drawUser[0].y)
#define starTint (drawUser[1].xyz)

#group 1
uniform sampler2D sunTex;

// Smooth 3D portable integer-hashed gradient noise at frequency `res`, in roughly [-1, 1]
float snoise(vec3 uv, float res) {
    return gradNoise(uv * res, 17u);
}

// 4-octave FBM in [-1, 1]
float fbm4(vec3 p, float baseFreq) {
    float acc = 0.0;
    float amp = 0.52;
    float freq = baseFreq;
    for (int i = 0; i < 4; i++) {
        acc += snoise(p, freq) * amp;
        freq *= 2.05;
        amp *= 0.5;
        p += vec3(0.37, -0.23, 0.19);
    }
    return acc;
}

void main() {
    vec3 N = normalize(normal);
    vec3 V = normalize(eye - pos);
    vec3 P = normalize(vertPos);

    // Differential solar rotation: equator drifts slightly faster than poles
    float lat = P.y;
    float rotAngle = time * (0.018 - 0.008 * lat * lat);
    float ca = cos(rotAngle);
    float sa = sin(rotAngle);
    vec3 Pr = vec3(P.x * ca - P.z * sa, P.y, P.x * sa + P.z * ca);

    // Slowly moving solar currents via two-stage 3D domain warping
    float tFlow = time * 0.055;
    vec3 warp1 = vec3(
        fbm4(Pr * 1.4 + vec3(tFlow, -tFlow * 0.4, tFlow * 0.25), 3.0),
        fbm4(Pr * 1.4 + vec3(-tFlow * 0.35, tFlow * 0.8, 3.1), 3.0),
        fbm4(Pr * 1.4 + vec3(1.7, -tFlow * 0.5, -tFlow * 0.7), 3.0)
    );

    vec3 flowPos = Pr * 1.85 + warp1 * 0.34;
    float currents = fbm4(flowPos + vec3(0.0, tFlow * 0.65, -tFlow * 0.45), 4.0) * 0.5 + 0.5;

    // Bright magnetic plasma filaments (ridged turbulence along current shears)
    float ridgeRaw = 1.0 - abs(fbm4(Pr * 2.6 + warp1 * 0.55 - vec3(tFlow * 0.5, 0.0, tFlow * 0.35), 5.0));
    float filaments = pow(max(clamp(ridgeRaw, 0.0, 1.0), 1e-4), 3.2);

    // Shimmering high-frequency photosphere granulation
    float shimmerPhase = time * 0.32;
    float granA = snoise(Pr * 6.0 + warp1 * 0.25 + vec3(shimmerPhase * 0.2, -shimmerPhase * 0.14, 0.0), 8.0);
    float granB = snoise(Pr * 10.0 - warp1 * 0.18 + vec3(-shimmerPhase * 0.16, shimmerPhase * 0.24, 1.3), 10.0);
    float shimmer = 0.5 + 0.5 * sin(time * 2.2 + granA * 5.0 + granB * 3.0);
    float granules = clamp(0.5 + 0.35 * granA + 0.20 * granB, 0.0, 1.0);

    // Blend with sun surface texture via 3D triplanar projection advected by solar currents
    // (avoids equirectangular mipmap wrap seam and polar pinching) and decode from sRGB to linear.
    vec3 triPos = Pr * 0.75 + warp1 * 0.06;
    vec3 triW = abs(Pr);
    triW = triW * triW;
    triW = triW * triW;
    triW /= max(triW.x + triW.y + triW.z, 1e-5);
    vec3 texSample =
        linear(max(texture(sunTex, triPos.zy).rgb, vec3(0.0))) * triW.x
      + linear(max(texture(sunTex, triPos.xz).rgb, vec3(0.0))) * triW.y
      + linear(max(texture(sunTex, triPos.xy).rgb, vec3(0.0))) * triW.z;

    // Combine into a high-contrast plasma heat field [0..1.5+]
    float heat = clamp(currents * 0.62 + granules * 0.28 + filaments * 0.45, 0.0, 1.45);
    // Dark magnetic sunspot pockets in the coolest eddies
    float spots = smoothstep(0.18, 0.36, currents + 0.15 * granA);

    // Rich thermal ramp: deep molten crimson-orange -> blazing gold -> incandescent white-hot core
    vec3 coolCol = starTint * vec3(0.45, 0.12, 0.02);
    vec3 midCol  = starTint * vec3(1.15, 0.62, 0.16);
    vec3 hotCol  = mix(starTint * vec3(1.45, 1.20, 0.72), vec3(1.60, 1.52, 1.38), 0.55);

    vec3 plasma = mix(coolCol, midCol, smoothstep(0.15, 0.62, heat));
    plasma = mix(plasma, hotCol, smoothstep(0.58, 1.15, heat));
    plasma *= mix(0.42, 1.0, spots);
    plasma = mix(plasma, plasma * (0.75 + 0.65 * texSample), 0.45);

    // Incandescent flare ridges & shimmering hotspots
    float flareBoost = filaments * (0.85 + 0.45 * shimmer) * 2.2;
    plasma += hotCol * flareBoost;

    // Subtle inner limb darkening + fierce blazing HDR coronal Fresnel rim
    // Clamp strictly inside (0, 1) so pow(NdotV, 0.45) and pow(1.0 - NdotV, 2.8)
    // can never evaluate pow(<= 0.0, frac) -> NaN and poison the bloom blur passes.
    float NdotV = clamp(dot(N, V), 1e-4, 1.0 - 1e-4);
    float innerLimb = 0.48 + 0.52 * pow(NdotV, 0.45);
    float coronaRim = pow(1.0 - NdotV, 2.8) * (1.2 + 0.45 * filaments + 0.25 * shimmer);
    vec3 coronaColor = mix(starTint * vec3(1.4, 0.75, 0.25), vec3(1.5, 1.35, 1.05), 0.45);

    // Living solar pulse
    float pulse = 1.0 + 0.03 * sin(time * 0.85) + 0.02 * sin(time * 2.1);

    // Strong HDR emission so bloom radiates genuine stellar magnitude (capped for RGBA16F safety)
    vec3 finalColor = (plasma * innerLimb + coronaColor * coronaRim * 2.4) * starTemp * pulse * 3.8;
    finalColor = clamp(finalColor, vec3(0.0), vec3(64.0));

    setAlbedo(finalColor);
    setAlpha(1.0);
    setDepth();
    setNormal(N);
    setRoughness(0);
    setMaterial(Material_NoShade);
}
