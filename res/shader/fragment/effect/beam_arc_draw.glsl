#include fragment
#include draw_block
#include beam

// An electric arc (vertex/billboard/beam): a jagged channel pinned at both ends, struck anew many
// times a second, each strike flashing and dying down, with forks that leave it and die out; additive.
//   drawUser: see vertex/billboard/beam

#define STRIKES 22.0  // a second

// A jagged offset across the arc at `a` (half widths along it), for strike `strike`; the finest of
// its four scales only where the pixels can show it.
float jag(float a, int strike, float detail) {
  float o = 0.0;
  float amp = 0.5;
  float freq = 0.08;
  int scales = detail > 0.5 ? 4 : 2;
  for (int i = 0; i < scales; i++) {
    // Straight runs between sharp turns, as a spark's path has.
    float f = a * freq;
    int k = int(floor(f));
    float p = latticeValue(ivec3(k, strike, i), 41u);
    float q = latticeValue(ivec3(k + 1, strike, i), 41u);
    o += amp * (mix(p, q, fract(f)) - 0.5);
    amp *= 0.5;
    freq *= 2.3;
  }
  return o;
}

void main() {
  BeamPoint b = beamPoint();
  float beat = time * STRIKES + seed;
  int strike = int(floor(beat));
  float struck = fract(beat);  // 0 as it strikes, 1 as the next does
  // Pinned at both ends: the wander grows from nothing at the projector and the target.
  float pin = sin(b.travel * PI);
  float channel = jag(b.along, strike, b.detail) * 1.3 * pin;
  float d = abs(b.x - channel);
  float bolt = glowLine(d, 26.0, b.pixels) + 0.35 * glowLine(d, 11.0, b.pixels);
  float glow = exp(-pow2(d * 5.0));

  // Forks: each leaves the channel somewhere along it and wanders off, thinning.
  float forks = 0.0;
  for (int i = 0; i < 3; i++) {
    float start = 0.1 + 0.7 * latticeValue(ivec3(strike, i, 0), 43u);
    float span = 0.06 + 0.14 * latticeValue(ivec3(strike, i, 1), 43u);
    float k = (b.travel - start) / span;
    if (k > 0.0 && k < 1.0) {
      float side = latticeValue(ivec3(strike, i, 2), 43u) > 0.5 ? 1.0 : -1.0;
      float fork = channel + side * k * 0.6 + jag(b.along * 1.7, strike + 1000 * (i + 1), b.detail) * 0.5 * k;
      forks += exp(-pow2((b.x - fork) * mix(24.0, 40.0, k))) * (1.0 - k);
    }
  }

  // The strike flashes, then its channel cools until the next.
  float flash = (0.65 + 0.75 * exp(-struck * 5.0)) * (0.8 + 0.2 * latticeValue(ivec3(strike, 7, 7), 43u));
  vec3 c = glowHot(color, 0.9) * (bolt * 2.4 + forks * 1.5) + color * glow * 0.45;
  outColor = vec4(c * (alpha * flash * b.light * vFog), 0.0);
  FRAGMENT_CORRECT_DEPTH;
}
