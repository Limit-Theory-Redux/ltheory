#include fragment
#include fog
#include math
#include noise
#include draw_block

// A fire plume from a breach in a burning hull, on an axis billboard (vertex/billboard/axis_draw):
// uv.x across it, uv.y along it (-1 at the breach, 1 at the tip). In space flames don't rise: they
// jet out of the hull. Turbulence streams outward along the plume; the root burns white-yellow, then
// orange and red, and the tip turns to dark soot. Past the root it splits into tongues, and near
// the tip it tears into puffs. Premultiplied alpha: the soot darkens what is
// behind it, the flame adds its light.
// Style 1 (drawUser[0].w) is a vent instead: escaping atmosphere out of a breach in a damaged hull,
// a pale jet thinning fast and sputtering, with sparks streaming out in it.
//   drawUser[0]: x seconds (wrapped), y strength (0 out .. 1 full), z seed, w style (0 fire, 1 vent)
//   drawUser[1]: xy size (half width, half length), set for the vertex shader

#define time (drawUser[0].x)
#define strength (drawUser[0].y)
#define seed (drawUser[0].z)

float smoothValue(vec2 x) {
  vec2 f = floor(x), i = fract(x);
  i = i * i * (3.0 - 2.0 * i);
  return mix(mix(noise(f), noise(f + vec2(1, 0)), i.x),
             mix(noise(f + vec2(0, 1)), noise(f + vec2(1, 1)), i.x), i.y);
}

float turbulence(vec2 p) {
  float sum = 0.0, amp = 0.5;
  for (int k = 0; k < 4; k++) { sum += amp * smoothValue(p); p = p * 2.07 + 13.1; amp *= 0.5; }
  return sum / 0.9375;
}

// A vent: a narrow jet of escaping gas widening fast, sputtering, and sparks in it.
vec4 vent(float t) {
  float width = mix(0.12, 1.0, sqrt(t));
  float x = uv.x / width + (turbulence(vec2(t * 2.0 - time * 2.5, seed)) - 0.5) * 0.4 * t;
  float n = turbulence(vec2(x * 2.5 + seed, t * 6.0 - time * 9.0));
  float jet = (1.0 - smoothstep(0.1, 0.8, abs(x) + (n - 0.5) * 0.8)) * (1.0 - smoothstep(0.15, 1.0, t))
            * smoothstep(0.0, 0.03, t);
  float sputter = 0.55 + 0.45 * smoothstep(0.2, 0.8, sin(time * 2.7 + seed * 2.0) * 0.5 + 0.5);
  float density = jet * (0.35 + 0.8 * n) * sputter;
  // Sparks: short streaks in cells streaming outward, a few lit.
  vec2 sp = vec2(x * 5.0, t * 3.0 - time * 3.5 - seed);
  vec2 cell = floor(sp), f = fract(sp);
  float h = noise(cell + seed);
  float spark = step(0.82, h) * (1.0 - smoothstep(0.0, 0.07, abs(f.x - 0.5 - (h - 0.91) * 3.0)))
              * (1.0 - smoothstep(0.0, 0.3, abs(f.y - 0.5))) * (1.0 - t) * step(abs(x), 1.0);
  vec3 c = vec3(0.55, 0.68, 0.95) * density * 0.7 + vec3(1.0, 0.65, 0.25) * spark * 7.0;
  return vec4(c, density * 0.35) * strength;
}

void main() {
  float t = uv.y * 0.5 + 0.5;  // 0 at the breach, 1 at the tip
  if (drawUser[0].w > 0.5) {
    outColor = applyFogPremult(vent(t), pos);
    FRAGMENT_CORRECT_DEPTH;
    return;
  }
  // The plume widens as it goes, and wavers.
  float width = mix(0.3, 1.0, sqrt(t));
  float waver = (turbulence(vec2(t * 3.0 - time * 1.7, seed)) - 0.5) * 0.6 * t;
  float x = uv.x / width + waver;
  // Turbulence streaming out of the breach; it frays the plume's edge into tongues.
  float n = turbulence(vec2(x * 1.8 + seed, t * 4.0 - time * 3.2));
  float fine = turbulence(vec2(x * 5.0 - seed, t * 9.0 - time * 6.0));
  float flicker = 0.85 + 0.15 * sin(time * 17.0 + seed * 3.0);
  float edge = abs(x) + (n - 0.5) * 1.3 * (0.3 + t) + (fine - 0.5) * 0.35;
  float body = (1.0 - smoothstep(0.2, 0.75, edge)) * (1.0 - smoothstep(0.45 + 0.3 * n, 1.0, t)) * smoothstep(0.0, 0.05, t);
  // Ragged, not a jet: past the root the plume splits into licking tongues, and toward the tip it
  // breaks into puffs that tear off and stream away.
  float split = smoothstep(0.08, 0.4, t);
  float tongues = smoothstep(-0.2, 0.5, sin((x + (n - 0.5) * 0.9) * 7.0 + seed * 5.0 + sin(time * 2.3 + seed) * 0.8));
  float blobs = smoothValue(vec2(x * 2.2 + seed * 3.0, t * 5.0 - time * 4.5));
  float puffs = smoothstep(0.42, 0.62, blobs);
  body *= mix(1.0, tongues, split * 0.85) * mix(1.0, puffs, smoothstep(0.4, 0.85, t));
  float density = smoothstep(0.08, 0.7, body * (0.55 + 0.9 * n));
  // Heat falls off along the plume; where it is cool, soot.
  float heat = density * (1.2 - t * 1.1) * flicker * (0.8 + 0.4 * fine);
  vec3 flame = vec3(1.0, 0.22, 0.04) * smoothstep(0.05, 0.45, heat)
             + vec3(0.0, 0.42, 0.12) * smoothstep(0.35, 0.85, heat)
             + vec3(0.0, 0.3, 0.55) * smoothstep(0.8, 1.3, heat);
  float soot = smoothstep(0.35, 0.8, t) * density;
  float alpha = clamp(density * 0.85 + soot * 0.4, 0.0, 1.0) * strength;
  vec3 c = flame * 3.5 * (1.0 - soot * 0.7) * strength;
  outColor = applyFogPremult(vec4(c * density, alpha), pos);
  FRAGMENT_CORRECT_DEPTH;
}
