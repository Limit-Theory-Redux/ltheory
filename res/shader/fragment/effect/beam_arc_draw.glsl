#include fragment
#include fog
#include math
#include noise
#include draw_block

// An electric arc, on an axis billboard (vertex/billboard/axis_draw, mesh from 0 to 1 along):
// uv.x across it, uv.y from the projector (0) to the target (1). A jagged main channel pinned at
// both ends, re-struck many times a second, with forks that leave it and die out; additive.
//   drawUser[0]: rgb colour, w brightness
//   drawUser[1]: xy size (half width, length), z seed, w seconds (wrapped)

#define color (drawUser[0].xyz)
#define alpha (drawUser[0].w)
#define size (drawUser[1].xy)
#define seed (drawUser[1].z)
#define time (drawUser[1].w)

vec3 hot(vec3 c, float whiteness) {
  vec3 h = mix(c, vec3(1.0), whiteness);
  return h * (h / max(avg(h), 1e-3));
}

// A jagged offset across the arc at `a` (half widths along it), for strike `strike`.
float jag(float a, float strike) {
  float o = 0.0;
  float amp = 0.5;
  float freq = 0.08;
  for (int i = 0; i < 4; i++) {
    o += amp * (valueNoise(vec2(a * freq, strike * 7.13 + float(i) * 19.7)) - 0.5);
    amp *= 0.5;
    freq *= 2.3;
  }
  return o;
}

void main() {
  float x = uv.x;
  float travel = saturate(uv.y);
  float along = travel * size.y / max(size.x, 1e-6);
  float strike = floor(time * 22.0) + seed;
  // Pinned at both ends: the wander grows from nothing at the projector and the target.
  float pin = sin(travel * PI);
  float channel = jag(along, strike) * 1.3 * pin;
  float d = abs(x - channel);
  float bolt = exp(-pow2(d * 26.0));
  float glow = exp(-pow2(d * 5.0));

  // Two forks: each leaves the channel somewhere along it and wanders off, fading.
  float forks = 0.0;
  for (int i = 0; i < 2; i++) {
    float fi = float(i);
    float start = 0.15 + 0.6 * noise(strike * 3.1 + fi * 11.0);
    float span = 0.08 + 0.12 * noise(strike * 5.7 + fi);
    float k = (travel - start) / span;
    if (k > 0.0 && k < 1.0) {
      float side = noise(strike + fi * 2.0) > 0.5 ? 1.0 : -1.0;
      float fork = channel + side * k * 0.6 + jag(along * 1.7 + fi * 50.0, strike + fi) * 0.5 * k;
      forks += exp(-pow2((x - fork) * 30.0)) * (1.0 - k);
    }
  }

  float flicker = 0.75 + 0.25 * noise(strike * 1.37);
  float ends = smoothstep(0.0, 0.01, travel) * (1.0 - smoothstep(0.99, 1.0, travel));
  vec3 c = hot(color, 0.9) * (bolt * 2.6 + forks * 1.4) + color * glow * 0.45;
  outColor = vec4(applyFogLight(c * alpha * flicker * ends, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
