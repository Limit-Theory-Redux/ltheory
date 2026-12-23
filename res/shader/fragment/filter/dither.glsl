#version 330
#include dither

#group 2
layout(std140) uniform Params {
    float strength;
};
#group 3
uniform sampler2D src;
in vec2 uv;
out vec4 outColor;

// Remap uniform [0, 1] Interleaved Gradient Noise to a triangular PDF in [-1, 1]
float triangularDither(vec2 fragCoord) {
    float orig = ditherAt(fragCoord) * 2.0 - 1.0;
    return sign(orig) * (1.0 - sqrt(max(0.0, 1.0 - abs(orig))));
}

void main() {
    vec3 color = texture(src, uv).rgb;
    float noise = triangularDither(gl_FragCoord.xy) * (strength / 255.0);
    outColor = vec4(clamp(color + noise, 0.0, 1.0), 1.0);
}