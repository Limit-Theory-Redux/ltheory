#include fragment

// One level of the streak's chain and all the wider ones: each twice as wide and half as bright as the one
// before, so together they fall off as one over the distance, as a cylinder's flare does.
#group 2
layout(std140) uniform Params {
  float texel;    // the wider level's, across
  float stretch;  // how much of the wider levels is kept, 0..1
};
#group 3
uniform sampler2D src;
uniform sampler2D srcWide;

void main() {
  vec4 wide = 0.5 * texture(srcWide, uv)
            + 0.25 * (texture(srcWide, uv - vec2(texel, 0.0)) + texture(srcWide, uv + vec2(texel, 0.0)));
  outColor = texture(src, uv) + stretch * wide;
}
