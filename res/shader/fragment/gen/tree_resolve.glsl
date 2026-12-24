#include common

// A row of a tree's views, gathered from kOver x kOver samples a texel into its pictures: each value the samples' sum
// over all of them, so times the coverage (include/tree_images).

layout(location = 0) out vec4 outLook;
layout(location = 1) out vec4 outForm;

#group 2
layout(std140) uniform Params {
  vec4 origin;  // x, y: the row's first texel
};

#group 3
uniform sampler2D lookSamples;
uniform sampler2D formSamples;

const int kOver = 4;

void main() {
  ivec2 first = (ivec2(gl_FragCoord.xy) - ivec2(origin.xy)) * kOver;
  vec4 look = vec4(0.0), form = vec4(0.0);
  for (int j = 0; j < kOver; ++j) {
    for (int i = 0; i < kOver; ++i) {
      vec4 s = texelFetch(lookSamples, first + ivec2(i, j), 0);
      look += vec4(s.xyz * s.w, s.w);
      form += texelFetch(formSamples, first + ivec2(i, j), 0) * s.w;
    }
  }
  outLook = look / float(kOver * kOver);
  outForm = form / float(kOver * kOver);
}
