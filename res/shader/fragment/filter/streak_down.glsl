#include fragment

// The next level of the streak's chain: half as wide, as tall.
#group 2
layout(std140) uniform Params {
  float texel;  // the source's, across
};
#group 3
uniform sampler2D src;

void main() {
  outColor = 0.375 * (texture(src, uv + vec2(-texel, 0.0)) + texture(src, uv + vec2(texel, 0.0)))
           + 0.125 * (texture(src, uv + vec2(-3.0 * texel, 0.0)) + texture(src, uv + vec2(3.0 * texel, 0.0)));
}
