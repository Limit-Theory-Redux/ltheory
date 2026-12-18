/* -- Asteroid mineral tint -----------------------------------------------------
   A rock's colour from its seed (0..1, the same for the far instanced rock and
   the near entity that takes its place): mostly greys and browns, now and then
   a rusty, carbon-dark, icy or olivine rock, with veins of a second mineral
   following `p` (the rock's own space, so they turn with it).
----------------------------------------------------------------------------- */

float asteroidHash(float x) {
  return fract(sin(x * 91.3458 + 17.17) * 47453.5453);
}

vec3 asteroidPalette(float k) {
  if (k < 0.30) return vec3(1.00, 1.00, 1.00);   // grey stone
  if (k < 0.50) return vec3(1.10, 0.98, 0.84);   // tan
  if (k < 0.64) return vec3(1.22, 0.86, 0.66);   // rust, iron-rich
  if (k < 0.78) return vec3(0.58, 0.56, 0.55);   // carbonaceous, dark
  if (k < 0.88) return vec3(0.92, 0.98, 1.14);   // icy, bluish
  if (k < 0.95) return vec3(0.92, 1.04, 0.80);   // olivine, greenish
  return vec3(1.18, 1.06, 0.90);                 // pale, metal-bright
}

vec3 asteroidTint(float seed, vec3 p, vec3 c) {
  float h1 = asteroidHash(seed);
  float h2 = asteroidHash(seed + 3.71);
  float h3 = asteroidHash(seed + 7.13);
  vec3 base = asteroidPalette(h1);
  /* A little brightness spread so no two of a kind look the same */
  base *= 0.85 + 0.3 * h2;
  /* Veins: thin bands of a second mineral through about half the rocks */
  vec3 vein = asteroidPalette(fract(h1 + 0.37 + 0.5 * h3));
  vec3 dir = normalize(vec3(h2 - 0.5, h3 - 0.5, 0.35));
  float band = abs(sin(dot(p, dir) * (9.0 + 14.0 * h3) + sin(dot(p, dir.zxy) * 5.0)));
  float veins = step(0.5, h3) * (1.0 - smoothstep(0.0, 0.12, band));
  vec3 tint = mix(base, vein * 1.25, veins * 0.7);
  /* Saturate the tint a touch more on the lit, light-coloured stone */
  float l = dot(c, vec3(0.3, 0.59, 0.11));
  return mix(vec3(l), c, 1.15) * tint;
}
