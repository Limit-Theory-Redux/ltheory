#include fragment
#include fog
#include math
#include noise
#include draw_block

// A death blast's gas shell on a camera-facing billboard (vertex/billboard/quad_draw): the hull's air,
// fuel and vaporised metal flung out in a spherical shell (no shockwave in vacuum: nothing carries
// one), seen as a ring, brightest at its rim where the eye looks along the shell, with a faint glow
// over its face. Torn by noise into streaks round the rim; hot white-orange at first, cooling to a
// dim blue-grey as it thins out of sight within a second. Additive.
//   drawUser[0]: x the shell's radius in the billboard's size (0..1), y its brightness, z seed,
//                w age (0..1 of its life)
//   drawUser[1]: x the billboard's half size (game units), for the vertex shader

#define radius (drawUser[0].x)
#define bright (drawUser[0].y)
#define seed (drawUser[0].z)
#define age (drawUser[0].w)

// Value noise round the ring: `cells` smooth bumps once round (seamless where the angle wraps).
float smoothRing(float angle, float cells, float s) {
  float x = (angle / 6.2832 + 0.5) * cells;
  float i = floor(x), f = fract(x);
  f = f * f * (3.0 - 2.0 * f);
  return mix(noise(vec2(mod(i, cells), s)), noise(vec2(mod(i + 1.0, cells), s)), f);
}

void main() {
  float r = length(uv);
  if (r > 1.0 || radius <= 0.0) discard;
  float angle = atan(uv.y, uv.x);
  // The shell's thickness grows as it spreads; noise frays the rim into streaks along the radius.
  float thick = radius * mix(0.18, 0.4, age);
  float streak = smoothRing(angle, 23.0, seed) * 0.6 + smoothRing(angle, 71.0, seed + 3.1) * 0.4;
  float shellR = radius * (1.0 - 0.04 * streak);
  // Through a shell of radius R and thickness t at a distance r from its centre: the path length,
  // most where the eye grazes it (the rim).
  float outer = shellR, inner = max(shellR - thick, 0.0);
  float path = sqrt(max(outer * outer - r * r, 0.0)) - sqrt(max(inner * inner - r * r, 0.0));
  float density = path / max(thick, 1e-4) * 0.22;
  // Clumpy, not a clean ring: the gas is torn into tongues round the rim and thins between them.
  density *= 0.3 + 0.7 * streak * streak;
  // Feathered out past the rim (no hard edge).
  density += exp(-abs(r - shellR) / max(thick * 0.8, 1e-4)) * 0.12 * streak;
  density *= 1.0 - smoothstep(0.85, 1.0, r);
  vec3 hot = vec3(1.0, 0.8, 0.55), cool = vec3(0.35, 0.45, 0.7);
  vec3 c = mix(hot, cool, smoothstep(0.1, 0.7, age)) * density * bright;
  outColor = vec4(applyFogLight(c, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
