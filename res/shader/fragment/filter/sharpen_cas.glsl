#version 330
/* -- Sharpening that spares edges ----------------------------------------------------------------------
   Raises a pixel's difference from its four neighbours, the less the more they differ among themselves, after
   AMD's contrast adaptive sharpening. Fine texture gains the full strength; an edge, already sharp and smoothed by
   the anti-aliasing before this pass, is nearly left alone, so its smoothed stairs do not come back as teeth.
   The image is linear light of any brightness: only the ratio of the darkest to the brightest counts.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    float casSharpness;  // 0.0 = none, 1.0 = strong
    vec2 size;
};
#group 3
uniform sampler2D src;

in vec2 uv;
out vec4 outColor;

float lumaOf(vec3 c) {
    return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

void main() {
    vec3 col = texture(src, uv).rgb;
    float M = lumaOf(col);
    float N = lumaOf(texture(src, uv + vec2(0.0, 1.0) / size).rgb);
    float S = lumaOf(texture(src, uv + vec2(0.0, -1.0) / size).rgb);
    float E = lumaOf(texture(src, uv + vec2(1.0, 0.0) / size).rgb);
    float W = lumaOf(texture(src, uv + vec2(-1.0, 0.0) / size).rgb);
    float least = min(M, min(min(N, S), min(E, W)));
    float most = max(M, max(max(N, S), max(E, W)));

    // The neighbours' (negative) weight: on even ground it raises the difference by 4 `casSharpness`.
    float even = sqrt(clamp(least / max(most, 1e-6), 0.0, 1.0));
    float weight = -even * casSharpness / (1.0 + 4.0 * casSharpness);
    float sharp = clamp((M + weight * (N + S + E + W)) / (1.0 + 4.0 * weight), least, most);
    outColor = vec4(col * (sharp / max(M, 1e-4)), 1.0);
}
