#version 330

// The middle of the frame's light made small. Each texel is the mean of what it covers, so stars don't flicker in it.
#group 2
layout(std140) uniform Params {
    vec2 share;   // how much of the picture's width and height it shows
    vec2 texel;   // the target's texel, uv
};
#group 3
uniform sampler2D src;

in vec2 uv;
out vec4 outColor;

const int SIDE = 8;
const float MOST = 8.0;   // light above it is white in any case, and would spread over the texel

void main() {
    vec3 sum = vec3(0.0);
    for (int y = 0; y < SIDE; y++) {
        for (int x = 0; x < SIDE; x++) {
            vec2 q = uv + ((vec2(float(x), float(y)) + 0.5) / float(SIDE) - 0.5) * texel;
            q = (q - 0.5) * share + 0.5;
            sum += clamp(textureLod(src, q, 0.0).rgb, 0.0, MOST);
        }
    }
    outColor = vec4(sum / float(SIDE * SIDE), 1.0);
}
