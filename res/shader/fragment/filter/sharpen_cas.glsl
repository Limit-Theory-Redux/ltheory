#version 330

#group 2
layout(std140) uniform Params {
    float casSharpness;  // 0.0 = none, 1.0 = strong
    vec2 size;
};
#group 3
uniform sampler2D src;

in vec2 uv;
out vec4 outColor;

void main() {
    vec3 e = clamp(texture(src, uv).rgb, 0.0, 1.0);
    if (casSharpness <= 0.0) {
        outColor = vec4(e, 1.0);
        return;
    }

    vec2 rcpSize = 1.0 / size;
    vec3 b = clamp(texture(src, uv + vec2( 0.0,  1.0) * rcpSize).rgb, 0.0, 1.0);
    vec3 h = clamp(texture(src, uv + vec2( 0.0, -1.0) * rcpSize).rgb, 0.0, 1.0);
    vec3 f = clamp(texture(src, uv + vec2( 1.0,  0.0) * rcpSize).rgb, 0.0, 1.0);
    vec3 d = clamp(texture(src, uv + vec2(-1.0,  0.0) * rcpSize).rgb, 0.0, 1.0);

    // Local per-channel contrast bounds over the 5-tap cross
    vec3 mnRGB = min(min(min(d, e), min(f, b)), h);
    vec3 mxRGB = max(max(max(d, e), max(f, b)), h);

    // FidelityFX-style contrast-adaptive amplification: tapers near 0, 1, and high-contrast edges
    vec3 ampRGB = clamp(min(mnRGB, 1.0 - mxRGB) / max(mxRGB, vec3(1e-5)), 0.0, 1.0);
    ampRGB = sqrt(ampRGB);

    // Bounded negative lobe weight: 0.0 at casSharpness = 0.0, -1/5 at casSharpness = 1.0
    float peak = -0.2 * clamp(casSharpness, 0.0, 1.0);
    vec3 wRGB = ampRGB * peak;
    vec3 rcpWeightRGB = 1.0 / (1.0 + 4.0 * wRGB);

    vec3 outRGB = ((b + d + f + h) * wRGB + e) * rcpWeightRGB;
    outColor = vec4(clamp(outRGB, 0.0, 1.0), 1.0);
}