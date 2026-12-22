#version 330
#include bezier
in vec2 uv;
out vec4 fragColor;

#group 2
layout(std140) uniform Params {
    int mode;
    float exposure;
    vec2 size;
    // LimitTheory's curve: x = k, y = the power p, z = the input scale, w = the black point (see LimitTheory())
    vec4 ltCurve;
    // LimitTheory's shape: x = the black point's toe power n, y = how much of the highlights' hue to keep, 0..1
    vec4 ltShape;
    // The colour LUT on the display value (PostFxConfig tonemap.lut): x = its strength (0 = none), y = its size
    vec4 lutParams;
    // The vignette before the curve (PostFxConfig vignette.beforeCurve): x = its strength (0 = none), y = its hardness
    vec4 vignette;
    // The split-tone grade after the curve (see splitTone()): x = its strength, 0 = none. Per control
    // point i of the quartic (one lane per channel): its value at the bottom-left of the screen (gradeI),
    // and how it changes across the screen (gradeIu), up it (gradeIv) and along the diagonal, by
    // sqrt(u v) (gradeId).
    vec4 grade;
    vec4 grade1;
    vec4 grade1u;
    vec4 grade1v;
    vec4 grade1d;
    vec4 grade2;
    vec4 grade2u;
    vec4 grade2v;
    vec4 grade2d;
    vec4 grade3;
    vec4 grade3u;
    vec4 grade3v;
    vec4 grade3d;
};
#group 3
uniform sampler2D src;
uniform sampler3D lut;   // a size^3 colour LUT, display value in, display value out

vec3 Linear(vec3 c) { return c; }

vec3 Reinhard(vec3 c) { return c / (c + vec3(1.0)); }

vec3 ACES(vec3 x) {
    const float a = 2.51;
    const float b = 0.03;
    const float c = 2.43;
    const float d = 0.59;
    const float e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

vec3 Filmic(vec3 x) {
    x = max(vec3(0.0), x - 0.004);
    return (x * (6.2 * x + 0.5)) / (x * (6.2 * x + 1.7) + 0.06);
}

vec3 Uncharted2(vec3 x) {
    const float A = 0.15, B = 0.50, C = 0.10, D = 0.20, E = 0.02, F = 0.30;
    return ((x * (A * x + C * B) + D * E) / (x * (A * x + B) + D * F)) - E / F;
}

vec3 Lottes(vec3 x) {
    const vec3 a = vec3(1.6);
    const vec3 d = vec3(0.977);
    const vec3 hdrMax = vec3(8.0);
    const vec3 midIn = vec3(0.18);
    const vec3 midOut = vec3(0.267);
    
    const vec3 b = (-pow(midIn, a) + pow(hdrMax, a) * midOut) /
                   ((pow(hdrMax, a * d) - pow(midIn, a * d)) * midOut);
    const vec3 c = (pow(hdrMax, a * d) * pow(midIn, a) - pow(hdrMax, a) * pow(midIn, a * d) * midOut) /
                   ((pow(hdrMax, a * d) - pow(midIn, a * d)) * midOut);
    
    return pow(x, a) / (pow(x, a * d) * b + c);
}

vec3 Uchimura(vec3 x) {
    const float P = 1.0;  // max display brightness
    const float a = 1.0;  // contrast
    const float m = 0.22; // linear section start
    const float l = 0.4;  // linear section length
    const float c = 1.33; // black
    const float b = 0.0;  // pedestal
    
    float l0 = ((P - m) * l) / a;
    float L0 = m - m / a;
    float L1 = m + (1.0 - m) / a;
    float S0 = m + l0;
    float S1 = m + a * l0;
    float C2 = (a * P) / (P - S1);
    float CP = -C2 / P;
    
    vec3 w0 = vec3(1.0 - smoothstep(0.0, m, x));
    vec3 w2 = vec3(step(m + l0, x));
    vec3 w1 = vec3(1.0) - w0 - w2;
    
    vec3 T = vec3(m) * pow(x / m, vec3(c)) + vec3(b);
    vec3 S = vec3(P) - (vec3(P) - vec3(S1)) * exp(CP * (x - vec3(S0)));
    vec3 L = m + a * (x - vec3(m));
    
    return T * w0 + L * w1 + S * w2;
}

vec3 GranTurismo(vec3 x) {
    const float P = 1.0;  // max display brightness
    const float a = 1.0;  // contrast
    const float m = 0.22; // linear section start
    const float l = 0.4;  // linear section length
    const float c = 1.33; // black tightness
    const float b = 0.0;  // pedestal
    
    float l0 = ((P - m) * l) / a;
    float L0 = m - m / a;
    float L1 = m + (1.0 - m) / a;
    float S0 = m + l0;
    float S1 = m + a * l0;
    float C2 = (a * P) / (P - S1);
    float CP = -C2 / P;
    
    vec3 w0 = 1.0 - smoothstep(0.0, m, x);
    vec3 w2 = step(m + l0, x);
    vec3 w1 = 1.0 - w0 - w2;
    
    vec3 T = m * pow(x / m, vec3(c)) + b;
    vec3 S = P - (P - S1) * exp(CP * (x - S0));
    vec3 L = m + a * (x - m);
    
    return T * w0 + L * w1 + S * w2;
}

vec3 NarkowiczACES(vec3 x) {
    const float a = 2.51;
    const float b = 0.03;
    const float c = 2.43;
    const float d = 0.59;
    const float e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

vec3 ReinhardExtended(vec3 v, float max_white) {
    vec3 numerator = v * (1.0 + (v / vec3(max_white * max_white)));
    return numerator / (1.0 + v);
}

vec3 ReinhardLuminance(vec3 color) {
    float lum = dot(color, vec3(0.2126, 0.7152, 0.0722));
    float toneMappedLum = lum / (1.0 + lum);
    return color * (toneMappedLum / lum);
}

vec3 AgX(vec3 val) {
    const mat3 agx_mat = mat3(
        0.842479062253094, 0.0423282422610123, 0.0423756549057051,
        0.0784335999999992, 0.878468636469772, 0.0784336,
        0.0792237451477643, 0.0791661274605434, 0.879142973793104
    );
    
    const mat3 agx_mat_inv = mat3(
        1.19687900512017, -0.0528968517574562, -0.0529716355144438,
        -0.0980208811401368, 1.15190312990417, -0.0980434501171241,
        -0.0990297440797205, -0.0989611768448433, 1.15107367264116
    );
    
    const float min_ev = -12.47393;
    const float max_ev = 4.026069;
    
    // Input transform
    val = agx_mat * val;
    
    // Log2 space encoding
    val = clamp(log2(val), min_ev, max_ev);
    val = (val - min_ev) / (max_ev - min_ev);
    
    // Apply sigmoid
    val = clamp(val, 0.0, 1.0);
    vec3 x2 = val * val;
    vec3 x4 = x2 * x2;
    val = + 15.5     * x4 * x2
          - 40.14    * x4 * val
          + 31.96    * x4
          - 6.868    * x2 * val
          + 0.4298   * x2
          + 0.1191   * val
          - 0.00232;
    
    // Output transform
    return agx_mat_inv * val;
}

// Josh Parnell's tonemap from the original Limit Theory (filter/tonemap.glsl, 2019): an exponential
// shoulder `1 - exp(-k * g^(p + g))` on the gamma-encoded value g. Near black it is close to plain sRGB,
// so dim, coloured nebulae keep their hue instead of crushing to black, and highlights roll off to white
// over a wide range instead of clipping. Before it, the scaled value x goes through a black point b with a
// toe of power n, x * x^n / (x^n + b^n): values well under b sink toward black (the space haze's veil). With
// n = 1 (x^2 / (x + b)) values well over b lose b; a higher n leaves them nearly whole and sinks the shadows
// harder. Per channel, the shoulder turns bright colours white; keeping the hue blends in the curve applied
// to the brightest channel, the others in proportion. Returns linear (main() encodes it again).
float ltShoulder(float x) {
    float g = pow(x, 1.0 / 2.2);
    return pow(1.0 - exp(-ltCurve.x * pow(g, ltCurve.y + g)), 2.2);
}

vec3 LimitTheory(vec3 x) {
    x = max(x * ltCurve.z, vec3(0.0));
    float b = max(ltCurve.w, 1e-6);
    if (ltShape.x == 1.0) {
        x = x * x / (x + b);
    } else {
        vec3 xn = pow(x, vec3(ltShape.x));
        x = x * xn / (xn + pow(b, ltShape.x));
    }
    vec3 g = pow(x, vec3(1.0 / 2.2));
    vec3 c = pow(1.0 - exp(-ltCurve.x * pow(g, vec3(ltCurve.y) + g)), vec3(2.2));
    float m = max(x.r, max(x.g, x.b));
    if (ltShape.y > 0.0 && m > 1e-6) {
        c = mix(c, min(x * (ltShoulder(m) / m), vec3(1.0)), ltShape.y);
    }
    return c;
}

// The original Limit Theory's grade (in Josh Parnell's tonemap): each channel through its own quartic
// bezier with fixed ends 0 and 1, on the gamma-encoded display value, its three inner control points
// moving across the screen. With his points it lifts the shadows toward blue (more at the bottom), puts
// the red channel on an S-curve and warms the highlights toward the top right: a split tone with a
// gentle wash across the frame.
vec3 splitTone(vec3 linearColor) {
    vec3 g = pow(clamp(linearColor, 0.0, 1.0), vec3(1.0 / 2.2));
    float d = sqrt(uv.x * uv.y);
    vec3 p1 = grade1.xyz + uv.x * grade1u.xyz + uv.y * grade1v.xyz + d * grade1d.xyz;
    vec3 p2 = grade2.xyz + uv.x * grade2u.xyz + uv.y * grade2v.xyz + d * grade2d.xyz;
    vec3 p3 = grade3.xyz + uv.x * grade3u.xyz + uv.y * grade3v.xyz + d * grade3d.xyz;
    g = mix(g, beziernorm3(g, p1, p2, p3), grade.x);
    return pow(clamp(g, 0.0, 1.0), vec3(2.2));
}

vec3 Illustris(vec3 x) {
    // Designed for space rendering: deep blacks, smooth highlight rolloff, stellar contrast

    // Parameters tuned for space scenes
    const float blackPoint = 0.008;      // Crush near-blacks for deep space
    const float contrast = 1.4;          // Enhanced contrast for dramatic lighting
    const float shoulder = 0.85;         // Gentle shoulder to preserve star blooms
    const float invShoulder = 1.0 / shoulder;
    const float toe = 0.25;              // Steeper toe for rich blacks

    // Apply black crush
    x = max(vec3(0.0), x - blackPoint);

    // Split into luminance and chrominance to preserve color in highlights
    float lumIn = dot(x, vec3(0.2126, 0.7152, 0.0722));
    if (lumIn <= 0.0) {
        return vec3(0.0);
    }
    vec3 chroma = x / lumIn;

    // Apply contrast curve and shadow toe
    float cLum = pow(lumIn, contrast);
    float toeLum = cLum * pow(cLum / (cLum + toe), toe);

    // Monotonic soft-clip shoulder converging smoothly to 1.0 without float32 overflow
    float lum;
    if (toeLum <= 1.0) {
        lum = toeLum / pow(1.0 + pow(toeLum, invShoulder), shoulder);
    } else {
        lum = 1.0 / pow(1.0 + pow(1.0 / toeLum, invShoulder), shoulder);
    }

    // Reconstruct color with enhanced saturation in midtones
    vec3 color = chroma * lum;

    // Subtle saturation boost in midtones (space nebulae, engine glows)
    float midtones = exp(-pow((lum - 0.3) / 0.4, 2.0));
    float satBoost = 1.0 + 0.15 * midtones;
    color = mix(vec3(lum), color, satBoost);

    // Preserve luminance while smoothly desaturating saturated highlights that exceed 1.0
    float maxComp = max(color.r, max(color.g, color.b));
    if (maxComp > 1.0) {
        float t = (maxComp - 1.0) / max(maxComp - lum, 1e-5);
        color = mix(color, vec3(lum), clamp(t, 0.0, 1.0));
    }

    return clamp(color, 0.0, 1.0);
}

void main() {
    vec3 color = texture(src, uv).rgb * exposure;

    // The vignette on the HDR light, before the curve, as the original game had it: the corners darken, yet a
    // light there bright enough still shows through and blooms (the vignette pass after the curve caps it)
    if (vignette.x > 0.0) {
        vec2 uvp = vec2(1.0) - 2.0 * abs(vec2(0.5) - uv);
        color *= 1.0 - vignette.x * exp(-vignette.y * uvp.x);
        color *= 1.0 - vignette.x * exp(-vignette.y * uvp.y);
    }

    if (mode == 0)      color = Linear(color);
    else if (mode == 1) color = Reinhard(color);
    else if (mode == 2) color = ACES(color);
    else if (mode == 3) color = Filmic(color);
    else if (mode == 4) {
        color = Uncharted2(color);
        color /= Uncharted2(vec3(11.2));
    }
    else if (mode == 5) color = Lottes(color);
    else if (mode == 6) color = Uchimura(color);
    else if (mode == 7) color = GranTurismo(color);
    else if (mode == 8) color = NarkowiczACES(color);
    else if (mode == 9) color = ReinhardExtended(color, 4.0);
    else if (mode == 10) color = ReinhardLuminance(color);
    else if (mode == 11) color = AgX(color);
    else if (mode == 12) color = Illustris(color);
    else if (mode == 13) color = LimitTheory(color);

    // Clamp tonemapped linear output to [0, 1] before split-tone, gamma encoding,
    // and LUT lookup so no curve can leak NaNs (from pow of a negative) or clip
    // unbounded HDR values at the 8-bit backbuffer.
    color = clamp(color, 0.0, 1.0);

    if (grade.x > 0.0) color = splitTone(color);

    // Gamma correction
    color = pow(clamp(color, 0.0, 1.0), vec3(1.0 / 2.2));

    // The colour LUT, on the display value: texel centres span 0..1
    if (lutParams.x > 0.0) {
        vec3 c = clamp(color, 0.0, 1.0);
        vec3 graded = texture(lut, c * ((lutParams.y - 1.0) / lutParams.y) + 0.5 / lutParams.y).rgb;
        color = mix(color, graded, lutParams.x);
    }

    fragColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}