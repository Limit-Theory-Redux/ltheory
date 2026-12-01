#include fragment
#include fog
#include math
#include noise
#include draw_block

// The travel drive's effects, drawn additively by JumpEffectSystem on the quads
// of vertex/billboard/jumpfx_draw.glsl (uv -1..1 across each):
//   0 charge   the drive spooling up: a gathering glow, a ring that tightens
//              as the charge fills and sparks drawn in toward the ship
//   1 flash    the jump out or the arrival: a white-hot core with spikes
//   2 streak   the warp streak: brightest at the ship's end (uv.y = 1),
//              thinning down its length
//   3 shock    the arrival's shockwave: a ring that runs outward and fades,
//              torn by noise, with a faint fill behind its front
//   4 flare    the engines lighting for the jump: a wide horizontal flare
//
//   drawUser[0]: rgb colour, w shape
//   drawUser[1]: xy size (for the vertex stage), z progress 0..1, w strength
//   drawUser[2]: x seconds (wrapped), y seed

#define tint (drawUser[0].xyz)
#define shape (drawUser[0].w)
#define progress (drawUser[1].z)
#define strength (drawUser[1].w)
#define time (drawUser[2].x)
#define seed (drawUser[2].y)

vec3 hot(vec3 c, float core) {
  // Toward white where it is brightest.
  return mix(c, vec3(1.0), clamp(core, 0.0, 1.0));
}

vec3 charge(vec2 p) {
  float r = length(p);
  float a = atan(p.y, p.x);
  float k = progress;
  // The glow: a tight core that swells and breathes faster as the charge fills.
  float pulse = 0.85 + 0.15 * sin(time * mix(4.0, 18.0, k));
  float glow = (exp(-r * 18.0) * 1.2 + exp(-r * 6.0) * 0.25) * mix(0.2, 1.0, k * k) * pulse;
  // The ring: from the quad's edge in to the ship as the charge fills.
  float ringR = mix(0.9, 0.2, k);
  float ring = exp(-pow((r - ringR) * 45.0, 2.0)) * (0.2 + 0.6 * k);
  // Energy drawn in along spokes: dashes running inward, faster as it fills.
  float spokes = 0.6 * pow(abs(sin(a * 11.0 + seed * 7.0)), 60.0) + 0.4 * pow(abs(sin(a * 7.0 - seed * 3.0)), 80.0);
  float f = fract(r * 2.5 + time * mix(0.6, 2.5, k));
  float dashes = smoothstep(0.2, 0.9, f) * smoothstep(1.0, 0.92, f);
  float inflow = spokes * dashes * smoothstep(0.95, 0.5, r) * smoothstep(0.08, 0.3, r) * k;
  vec3 c = tint * (glow * 2.0 + ring * 2.0 + inflow * 1.6);
  return hot(c, glow * k * 0.6);
}

vec3 flash(vec2 p) {
  float r = length(p);
  float a = atan(p.y, p.x);
  float life = 1.0 - progress;
  float core = exp(-r * 14.0) * 8.0 + exp(-r * 4.0) * 1.5;
  // Six spikes, slightly turned per flash.
  float spikes = pow(abs(cos(3.0 * (a + seed))), 60.0) * exp(-r * 2.5) * 2.5;
  float halo = exp(-pow((r - 0.55 * sqrt(progress)) * 10.0, 2.0)) * 0.6;
  vec3 c = tint * (core + spikes + halo) * life * life;
  return hot(c, core * 0.2 * life);
}

vec3 streak(vec2 p) {
  float along = p.y * 0.5 + 0.5; // 0 at the far end, 1 at the ship
  float width = mix(0.35, 0.8, pow(along, 3.0));
  float across = exp(-(p.x * p.x) / (width * width * 0.25));
  float core = exp(-(p.x * p.x) / (width * width * 0.02));
  // Bright at the ship, a long tail still there far behind it, gone at its very end.
  float body = mix(0.25, 1.0, pow(along, 2.0)) * smoothstep(0.0, 0.15, along);
  // Fine filaments running down the length.
  float fil = 0.7 + 0.3 * sin(along * 60.0 - time * 50.0);
  float fade = 1.0 - progress;
  vec3 c = tint * (across * 1.2 * fil + core * 1.5) * body * fade;
  return hot(c, core * body * fade * 0.7);
}

vec3 shock(vec2 p) {
  float r = length(p);
  float a = atan(p.y, p.x);
  float front = sqrt(progress);
  // Torn along its length by smooth noise round the ring (cos/sin: no seam).
  float tear = smoothNoise(vec2(cos(a), sin(a)) * 3.0 + seed * 7.0 + progress * 1.5);
  float thick = mix(0.015, 0.07, progress) * (0.5 + tear);
  float ring = exp(-pow((r - front) / thick, 2.0));
  float fill = smoothstep(front, 0.0, r) * 0.15 * (1.0 - front);
  float fade = pow(1.0 - progress, 1.5);
  vec3 c = tint * (ring * 2.5 + fill) * fade;
  return hot(c, ring * fade * 0.4);
}

vec3 flare(vec2 p) {
  float k = progress;
  float wide = exp(-abs(p.y) * 40.0) * exp(-abs(p.x) * 1.5);
  float core = exp(-length(p * vec2(1.0, 1.0)) * 10.0);
  float flick = 0.9 + 0.1 * smoothNoise(vec2(time * 25.0, seed));
  vec3 c = tint * (wide * 2.5 + core * 4.0) * k * k * flick;
  return hot(c, core * k);
}

void main() {
  vec2 p = uv;
  vec3 c;
  if (shape < 0.5) c = charge(p);
  else if (shape < 1.5) c = flash(p);
  else if (shape < 2.5) c = streak(p);
  else if (shape < 3.5) c = shock(p);
  else c = flare(p);
  // Nothing at the quad's edge.
  float edge = shape > 1.5 && shape < 2.5 ? 1.0 : smoothstep(1.0, 0.9, length(p));
  outColor = vec4(applyFogLight(c * strength * edge, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
