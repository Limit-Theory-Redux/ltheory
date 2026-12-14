#ifndef include_travel_palette
#define include_travel_palette

/* -- The travel drive's colours ---------------------------------------------------
   The light streaming past a ship under its travel drive: its sheath
   (effect/travel_sheath) and the dust rushing past the eye (effect/dust_streak)
   pick their colours here, so the two match.

   Usage: #include travel_palette
     travelColor(h)   h 0..1 (a hash) -> HDR colour: blues and cyans most, violets
                      and pinks, a few white, now and then a warm one
     travelGasColor(h)  h 0..1 (smooth noise) -> the drive gas's colour: its patches
                      blended over a deep blue-violet
----------------------------------------------------------------------------- */

vec3 travelColor(float h) {
  if (h < 0.28) return vec3(0.15, 0.4, 2.0);
  if (h < 0.48) return vec3(0.1, 1.5, 1.7);
  if (h < 0.64) return vec3(1.2, 0.3, 2.0);
  if (h < 0.76) return vec3(1.8, 0.35, 1.1);
  if (h < 0.90) return vec3(1.3, 1.4, 1.8);
  return vec3(2.0, 1.0, 0.25);
}

// The drive's glowing gas at hash `h` (0..1, smooth noise): patches of the palette blended
// smoothly from one to the next over a deep blue-violet (light/travel_volume, effect/drive_path).
vec3 travelGasColor(float h) {
  float x = clamp(h * 1.25 - 0.1, 0.0, 0.999) * 6.0;
  float i = floor(x);
  vec3 a = travelColor((i + 0.5) / 6.0), b = travelColor((min(i + 1.0, 5.0) + 0.5) / 6.0);
  vec3 patch = mix(a, b, smoothstep(0.0, 1.0, fract(x))) * 0.8;
  return mix(vec3(0.22, 0.3, 1.0), patch, 0.7);
}

#endif
