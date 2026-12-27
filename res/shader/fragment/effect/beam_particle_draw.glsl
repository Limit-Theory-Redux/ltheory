#include fragment
#include draw_block
#include beam

// A particle beam (vertex/billboard/beam): a hot hairline core, two strands wound round it in a
// helix, and bright motes that stream from muzzle to target; additive.
//   drawUser: see vertex/billboard/beam

void main() {
  BeamPoint b = beamPoint();
  float core = glowLine(b.s, 16.0, b.pixels);
  float sheath = exp(-pow2(b.s * 3.0));
  vec3 c = glowHot(color, mix(0.2, 0.85, b.hot)) * core * 2.4 + color * sheath * mix(0.6, 0.35, b.hot);

  if (b.detail > 0.0) {
    // The strands draw in at the muzzle and wind out from it; each is brighter on the near side of
    // its turn, and passes behind the core on the far one.
    float reach = 0.45 * (1.0 - exp(-b.along * 0.15));
    float phase = b.along * 0.9 - time * 24.0 + seed;
    vec2 turn = vec2(sin(phase), cos(phase));
    float near = exp(-pow2((b.x - reach * turn.x) * 12.0)) * (0.55 + 0.45 * turn.y)
               + exp(-pow2((b.x + reach * turn.x) * 12.0)) * (0.55 - 0.45 * turn.y);
    // Motes: cells along the beam that run toward the target, each with a short tail.
    float cell = b.along * 0.35 - time * 60.0;
    float lit = latticeValue(ivec3(int(floor(cell)), int(seed), 0), 31u);
    float at = latticeValue(ivec3(int(floor(cell)), int(seed), 1), 31u) - 0.5;
    float into = fract(cell);
    float tail = into < 0.75 ? exp((into - 0.75) * 5.0) : exp(-pow2((into - 0.75) * 14.0));
    float mote = smoothstep(0.62, 0.75, lit) * tail * exp(-pow2((b.x - 0.6 * at) * 9.0));
    c += (glowHot(color, 0.4) * near * 1.1 + glowHot(color, 0.7) * mote * 2.0) * b.detail;
  }
  // Too thin to show them, the strands and motes are a glow round the core.
  c += color * exp(-pow2(b.s * 2.2)) * 0.5 * (1.0 - b.detail);
  outColor = vec4(c * (alpha * b.light * vFog), 0.0);
}
