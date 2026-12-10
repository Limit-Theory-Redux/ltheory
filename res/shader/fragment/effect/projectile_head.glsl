#include fragment
#include fog
#include math
#include noise
#include draw_block

// A projectile's head, on a camera-facing quad (vertex/billboard/quad_draw): uv from -1 to 1
// across it. Its look follows its style (`Enums.Weapon.ProjectileStyle`); drawn additively, so
// the bloom pass turns the brightest parts into glow.
//   drawUser[0]: rgb the shot's colour, w its brightness (fades as it dissipates)
//   drawUser[1]: x the quad's half size (vertex shader), y style, z seconds (wrapped), w seed

#define color (drawUser[0].xyz)
#define alpha (drawUser[0].w)
#define style (drawUser[1].y)
#define time (drawUser[1].z)
#define seed (drawUser[1].w)

#define STYLE_BOLT 0.0
#define STYLE_PLASMA 1.0
#define STYLE_SLUG 2.0
#define STYLE_TRACER 3.0
#define STYLE_ION 4.0
#define STYLE_MISSILE 5.0
#define STYLE_TORPEDO 6.0
#define STYLE_WAVE 7.0

bool isStyle(float s) { return abs(style - s) < 0.5; }

// A white-hot version of the colour, kept from going grey.
vec3 hot(vec3 c, float whiteness) {
  vec3 h = mix(c, vec3(1.0), whiteness);
  return h * (h / max(avg(h), 1e-3));
}

void main() {
  vec2 p = uv;
  float r = length(p);
  float angle = atan(p.y, p.x);
  float glow = exp(-sqrt(48.0 * r));        // a soft halo out to the quad's edge
  float point = exp(-sqrt(320.0 * r));      // a pin-point core
  vec3 c = vec3(0.0);

  if (isStyle(STYLE_BOLT)) {
    c = hot(color, 0.7) * point * 5.0 + color * glow * 0.9;
  } else if (isStyle(STYLE_PLASMA)) {
    // A churning glob: noise rolls round its rim, a hot core sits inside.
    float churn = valueNoise(vec3(p * 3.5, time * 6.0 + seed));
    float rim = exp(-pow2((r - 0.32 - 0.08 * churn) * 9.0));
    float body = exp(-pow2(r * 3.2)) * (0.75 + 0.5 * churn);
    c = hot(color, 0.5) * body * 2.2 + color * rim * 1.1 + color * glow * 0.6;
    c += hot(color, 0.85) * exp(-pow2(r * 9.0)) * 2.5;
  } else if (isStyle(STYLE_SLUG)) {
    // A pin-point slug with a sharp four-pointed glint.
    float rays = exp(-abs(p.x) * 60.0) + exp(-abs(p.y) * 60.0);
    rays *= exp(-r * 4.0);
    c = hot(color, 0.9) * (point * 6.0 + rays * 0.9) + color * glow * 0.5;
  } else if (isStyle(STYLE_TRACER)) {
    float flicker = 0.75 + 0.25 * noise(floor(time * 40.0) + seed * 13.0);
    c = (hot(color, 0.6) * point * 4.0 + color * glow * 0.7) * flicker;
  } else if (isStyle(STYLE_ION)) {
    // A crackling orb: a bright shell, arcs that flick round it and a cool core.
    float shell = exp(-pow2((r - 0.42) * 12.0));
    float arcs = 0.0;
    for (int i = 0; i < 3; i++) {
      float fi = float(i);
      float a = angle + time * (7.0 + 3.0 * fi) + seed + fi * 2.1;
      float bolt = valueNoise(vec2(a * 2.0, floor(time * 24.0) + fi * 17.0));
      float wobble = 0.42 + 0.35 * (bolt - 0.5);
      arcs += exp(-pow2((r - wobble) * 30.0)) * step(0.55, valueNoise(vec2(a * 1.3, fi + floor(time * 18.0))));
    }
    c = color * shell * 1.6 + hot(color, 0.8) * arcs * 1.8 + hot(color, 0.4) * exp(-pow2(r * 4.0)) * 1.4;
    c += color * glow * 0.8;
  } else if (isStyle(STYLE_MISSILE) || isStyle(STYLE_TORPEDO)) {
    // The motor's flare: a white point with a flickering star of rays.
    float torpedo = isStyle(STYLE_TORPEDO) ? 1.0 : 0.0;
    float flicker = 0.8 + 0.2 * noise(floor(time * 50.0) + seed * 7.0);
    float rays = pow(abs(cos(angle * 3.0 + seed)), 24.0) * exp(-r * 3.0);
    c = hot(color, 0.8) * point * 6.0 * flicker + color * (glow * 1.1 + rays * 0.6) * flicker;
    // A torpedo's warhead pulses on its own beat.
    float beat = 0.5 + 0.5 * sin(time * 9.0 + seed);
    c += torpedo * vec3(1.0, 0.25, 0.15) * exp(-pow2((r - 0.55) * 10.0)) * (0.6 + 1.6 * beat);
  } else if (isStyle(STYLE_WAVE)) {
    // A spinning ring broken into segments, a faint disc inside.
    float ring = exp(-pow2((r - 0.62) * 14.0));
    float segments = 0.55 + 0.45 * sin(angle * 6.0 - time * 14.0 + seed);
    float inner = exp(-pow2((r - 0.3) * 10.0)) * (0.5 + 0.5 * sin(angle * 3.0 + time * 9.0));
    c = hot(color, 0.6) * ring * segments * 2.4 + color * inner * 0.9 + color * glow * 0.5;
  } else {
    c = color * (point * 4.0 + glow);
  }

  // Fade the quad's corners to nothing, so its edge never shows.
  c *= saturate(1.0 - r);
  outColor = vec4(applyFogLight(c * alpha, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
