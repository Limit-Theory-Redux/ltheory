#version 330

// One direction of a Gaussian blur: exp(-(i / variance)^2) at i texels off, `radius` texels to each side
// at most and never further than it weighs anything. The texels are taken two at a time, between them
// where the linear filter weighs the two as the Gaussian does.

in vec2 uv;
out vec4 outColor;

#group 2
layout(std140) uniform Params {
    vec2 dir;
    vec2 size;
    int radius;
    float variance;
};
#group 3
uniform sampler2D src;

void main() {
  vec4 total = vec4(0.0);
  vec4 center = texture(src, uv);
  total += center;
  float tw = 1.0;
  float v = variance * variance;

  int reach = min(radius, int(ceil(3.4 * variance)));  // exp(-3.4^2) = 1e-5
  for (int i = 1; i <= reach; i += 2) {
    float fi = float(i);
    float wa = exp(-(fi * fi) / v);
    float wb = i < reach ? exp(-((fi + 1.0) * (fi + 1.0)) / v) : 0.0;
    float w = wa + wb;
    vec2 delta = (fi + wb / w) * (dir / size);
    vec4 c0 = texture(src, uv + delta);
    vec4 c1 = texture(src, uv - delta);
    total += w * c0;
    total += w * c1;
    tw += 2.0 * w;
  }

  outColor = total / tw;
}
