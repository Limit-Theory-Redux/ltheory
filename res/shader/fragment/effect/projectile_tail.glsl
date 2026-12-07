#include fragment
#include fog
#include math
#include noise
#include draw_block

// A streak behind a projectile, a piece of a missile's smoke trail or a muzzle flash's cone, on an
// axis billboard (vertex/billboard/axis_draw): uv.x across it, uv.y along it (-1 at the head or
// muzzle, 1 at the far end). Its look follows its style (`Enums.Weapon.ProjectileStyle`, plus the
// two below); drawn additively, except smoke, which is drawn premultiplied in the alpha pass (its
// alpha is its coverage; the other styles' alpha is 0).
//   drawUser[0]: rgb colour, w brightness
//   drawUser[1]: xy size (half width, half length) for the vertex shader, z seconds, w seed
//   drawUser[2]: x style; for smoke, y and z the trail's age (0 new .. 1 gone) at the near and far end,
//                w where the piece starts along the trail, in noise cells
//   drawUser[3]: x (smoke) the piece's length in noise cells; y, z its width at the near and far end
//                against the billboard's

#define color (drawUser[0].xyz)
#define alpha (drawUser[0].w)
#define size (drawUser[1].xy)
#define time (drawUser[1].z)
#define seed (drawUser[1].w)
#define style (drawUser[2].x)
#define ageNear (drawUser[2].y)
#define ageFar (drawUser[2].z)
#define cellStart (drawUser[2].w)
#define cellLength (drawUser[3].x)
#define widthNear (drawUser[3].y)
#define widthFar (drawUser[3].z)

#define STYLE_BOLT 0.0
#define STYLE_PLASMA 1.0
#define STYLE_SLUG 2.0
#define STYLE_TRACER 3.0
#define STYLE_ION 4.0
#define STYLE_MISSILE 5.0
#define STYLE_TORPEDO 6.0
#define STYLE_WAVE 7.0
#define STYLE_SMOKE 8.0
#define STYLE_MUZZLE 9.0

bool isStyle(float s) { return abs(style - s) < 0.5; }

vec3 hot(vec3 c, float whiteness) {
  vec3 h = mix(c, vec3(1.0), whiteness);
  return h * (h / max(avg(h), 1e-3));
}

void main() {
  float x = uv.x;
  float ax = abs(x);
  float t = uv.y * 0.5 + 0.5;  // 0 at the head, 1 at the far end
  // World distance along the streak, for patterns that must not stretch with its length.
  float along = t * size.y * 2.0;
  float across = size.x;
  vec3 c = vec3(0.0);
  float coverage = 0.0;  // smoke only: drawn premultiplied in the alpha pass, so it can darken

  if (isStyle(STYLE_BOLT)) {
    float core = exp(-pow2(x * 7.0));
    float halo = exp(-pow2(x * 2.2));
    float taper = pow(1.0 - t, 1.5);
    c = (hot(color, 0.7) * core * 2.4 + color * halo * 0.5) * taper;
  } else if (isStyle(STYLE_PLASMA)) {
    // A wake that frays: noise breaks it up and widens it with distance.
    float w = mix(0.35, 0.9, t);
    float fray = valueNoise(vec2(along / across * 0.8 - time * 18.0, x * 2.0 + seed));
    float body = exp(-pow2(x / w)) * pow(1.0 - t, 2.0);
    c = (hot(color, 0.4) * exp(-pow2(x * 5.0)) * 1.2 + color * (0.5 + 0.8 * fray)) * body;
  } else if (isStyle(STYLE_SLUG)) {
    // A long ionised trail: a hairline core and rings left at a steady spacing as the slug passed.
    float core = exp(-pow2(x * 14.0));
    float rings = pow(max(0.0, sin(along / across * 1.4 - time * 2.0)), 18.0) * exp(-pow2(x * 1.6));
    float fade = pow(1.0 - t, 1.2);
    c = (hot(color, 0.85) * core * 2.0 + color * rings * 0.7 + color * exp(-pow2(x * 3.0)) * 0.25) * fade;
  } else if (isStyle(STYLE_TRACER)) {
    float core = exp(-pow2(x * 8.0));
    float fade = pow(1.0 - t, 2.5);
    c = (hot(color, 0.5) * core * 1.8 + color * exp(-pow2(x * 2.5)) * 0.3) * fade;
  } else if (isStyle(STYLE_ION)) {
    // A faint wake crossed by short jagged sparks.
    float wake = exp(-pow2(x * 2.5)) * pow(1.0 - t, 2.0);
    float jag = valueNoise(vec2(along / across * 2.0, floor(time * 30.0) + seed)) - 0.5;
    float spark = exp(-pow2((x - jag * 1.2) * 12.0)) * step(0.6, valueNoise(vec2(along / across * 0.7, floor(time * 20.0))));
    c = color * wake * 0.7 + hot(color, 0.8) * spark * (1.0 - t) * 1.5;
  } else if (isStyle(STYLE_MISSILE) || isStyle(STYLE_TORPEDO)) {
    // The motor's flame, just behind it: a short hot cone.
    float w = mix(0.25, 0.8, t);
    float flame = exp(-pow2(x / w)) * pow(1.0 - t, 3.0);
    float flicker = 0.8 + 0.2 * valueNoise(vec2(t * 8.0 - time * 40.0, seed));
    c = (hot(color, 0.75) * exp(-pow2(x * 4.0)) * 2.0 + color) * flame * flicker * 1.6;
  } else if (isStyle(STYLE_WAVE)) {
    // A rippling wake: bands that run back along it.
    float ripple = 0.5 + 0.5 * sin(along / across * 2.2 - time * 30.0);
    float body = exp(-pow2(x * 1.4)) * pow(1.0 - t, 2.0);
    c = color * body * (0.25 + 0.75 * ripple) * 0.4;
  } else if (isStyle(STYLE_SMOKE)) {
    // Exhaust that glows where it is new and turns to dim, billowing smoke as it ages.
    // Noise in cells along the whole trail (continuous from piece to piece), billowing as it ages.
    float age = mix(ageNear, ageFar, t);
    float cell = cellStart + t * cellLength;
    x /= max(mix(widthNear, widthFar, t), 0.05);
    float spread = mix(0.3, 1.0, sqrt(age));
    float billow = valueNoise(vec3(cell, x * 1.8 + age * 2.0, seed)) * 0.6
                 + valueNoise(vec3(cell * 2.7, x * 3.5, seed + 7.0)) * 0.4;
    float density = exp(-pow2(x / spread)) * smoothstep(0.15, 0.75, billow + 0.25 * (1.0 - age))
                  * pow(1.0 - age, 1.8);
    vec3 ember = hot(color, 0.5) * exp(-age * 12.0) * 1.6;
    vec3 smoke = vec3(0.075, 0.072, 0.07);
    c = (ember + smoke) * density;
    coverage = saturate(density * 0.45);
  } else if (isStyle(STYLE_MUZZLE)) {
    // A muzzle flash's cone: a bright throat that spreads and fades, with flame tongues.
    float w = mix(0.2, 1.0, sqrt(t));
    float tongues = 0.6 + 0.4 * valueNoise(vec2(x * 3.0 + seed * 5.0, t * 4.0 + seed));
    float cone = exp(-pow2(x / w)) * pow(1.0 - t, 1.8) * tongues;
    c = (hot(color, 0.8) * exp(-pow2(x * 6.0)) * 2.5 + color * 1.2) * cone;
  }

  // Ends fade, so neither end of the billboard shows as an edge.
  // (Smoke pieces butt onto each other: only their sides fade.)
  float ends = isStyle(STYLE_SMOKE) ? saturate(1.2 - ax)
             : smoothstep(0.0, 0.04, t) * (1.0 - smoothstep(0.92, 1.0, t)) * saturate(1.2 - ax);
  // Drawn additively, dimmed by the fog in front; the smoke premultiplied, hiding
  // the fog's light behind it by its coverage and taking on the light in front
  vec4 layer = vec4(c * alpha * ends, coverage * alpha * ends);
  outColor = isStyle(STYLE_SMOKE) ? applyFogPremult(layer, pos) : vec4(applyFogLight(layer.rgb, pos), layer.a);
  FRAGMENT_CORRECT_DEPTH;
}
