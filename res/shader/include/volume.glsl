#ifndef include_volume
#define include_volume

/* -- What the marches through volumes share ---------------------------------------------
   The includer declares the fogNoise sampler (fragment/gen/fog_noise).
----------------------------------------------------------------------------- */

// The noise volume at x (in its cells: it repeats every 8), for a froxel
// `footprint` cells across (its mip: finer noise gives its mean).
vec4 noiseAt(vec3 x, float footprint) {
  return textureLod(fogNoise, x * 0.125, log2(max(footprint * 16.0, 1.0)));
}

// `span` widened by where the ray from o along d (in a box's own unit and axes, `unit` world units
// long) is inside the box of half size h; as it is where the ray misses the box.
vec2 withBox(vec2 span, vec3 o, vec3 d, vec3 h, float unit) {
  // An axis the ray runs across: never parallel to a side
  d = mix(d, vec3(1e-6), lessThan(abs(d), vec3(1e-6)));
  vec3 a = (-h - o) / d, b = (h - o) / d;
  vec3 lo = min(a, b), hi = max(a, b);
  float enter = max(lo.x, max(lo.y, lo.z)), leave = min(hi.x, min(hi.y, hi.z));
  if (leave <= max(enter, 0.0)) return span;
  return vec2(min(span.x, enter * unit), max(span.y, leave * unit));
}

#endif
