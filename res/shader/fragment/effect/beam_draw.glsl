#include fragment
#include draw_block
#include beam

// A laser beam (vertex/billboard/beam): a white-hot core in a haze of its colour, with the faint
// wall of the tube it burns through whatever drifts there. Pulses of power run down it, and dust in
// its path flares as it passes; additive.
//   drawUser: see vertex/billboard/beam

void main() {
  BeamPoint b = beamPoint();
  float core = glowLine(b.s, 10.0, b.pixels);
  float halo = 0.42 * exp(-pow2(b.s * 3.25)) + 0.10 / (1.0 + pow2(b.s * 5.0));
  float wall = 0.20 * exp(-pow2((b.s - 0.30) * 18.0));

  // Power runs toward the target in long swells and short beats; the swells move slower than light
  // would, to be seen.
  float swell = valueNoise1(b.along * 0.035 - time * 9.0, int(seed), 13u);
  float beat = valueNoise1(b.along * 0.22 - time * 40.0, int(seed), 17u);
  float power = 0.72 + 0.36 * swell + b.detail * 0.28 * (beat - 0.5);
  // Motes hang in space: they burn where they are, a few at a time.
  float cell = b.along * 0.6;
  float mote = latticeValue(ivec3(int(floor(cell)), int(floor(time * 6.0 + b.along * 0.013)), int(seed)), 23u);
  mote = smoothstep(0.93, 1.0, mote) * exp(-pow2((fract(cell) - 0.5) * 5.0)) * exp(-pow2(b.s * 4.0)) * b.detail;

  // Too thin to show a rim round it, the core cools to the beam's colour and its glow widens.
  halo += 0.35 * exp(-pow2(b.s * 2.0)) * (1.0 - b.hot);
  vec3 hot = mix(color, vec3(1.0, 0.90, 0.84), mix(0.12, 0.78, b.hot));
  vec3 c = (color * (halo + wall) + hot * core * 1.55) * power + glowHot(color, 0.5) * mote * 1.2;
  // The muzzle's glow, dying within a few widths; both ends soft.
  c += color * exp(-b.along * 0.25) * exp(-pow2(b.s * 1.8)) * 0.9;
  outColor = vec4(c * (alpha * b.light * vFog), 0.0);
}
