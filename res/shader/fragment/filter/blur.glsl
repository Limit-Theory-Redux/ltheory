#version 330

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
  vec4 center = texture(src, uv);
  if (radius <= 0 || variance <= 0.0) {
    outColor = center;
    return;
  }

  vec4 total = center;
  float tw = 1.0;
  float v = variance * variance;
  int maxRadius = min(radius, int(ceil(variance * 2.5)));
  vec2 stepDir = dir / size;

  for (int i = 1; i <= maxRadius; i += 2) {
    float f0 = float(i);
    float w0 = exp(-(f0 * f0) / v);
    if (i + 1 <= maxRadius) {
      float f1 = float(i + 1);
      float w1 = exp(-(f1 * f1) / v);
      float w = w0 + w1;
      if (w > 0.0) {
        float offset = (f0 * w0 + f1 * w1) / w;
        vec2 delta = offset * stepDir;
        total += w * (texture(src, uv + delta) + texture(src, uv - delta));
        tw += 2.0 * w;
      }
    } else {
      vec2 delta = f0 * stepDir;
      total += w0 * (texture(src, uv + delta) + texture(src, uv - delta));
      tw += 2.0 * w0;
    }
  }

  outColor = total / tw;
}
