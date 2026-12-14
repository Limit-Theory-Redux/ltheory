#include fragment
#include fog
#include math
#include noise
#include draw_block

// The travel drive's effects, drawn additively by JumpEffectSystem on the quads
// of vertex/billboard/jumpfx_draw.glsl (uv -1..1 across each):
//   2 streak   the warp streak: brightest at the ship's end (uv.y = 1),
//              thinning down its length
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
  if (shape < 2.5) c = streak(p);
  else c = flare(p);
  // Nothing at the quad's edge.
  float edge = shape > 1.5 && shape < 2.5 ? 1.0 : smoothstep(1.0, 0.9, length(p));
  outColor = vec4(applyFogLight(c * strength * edge, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
