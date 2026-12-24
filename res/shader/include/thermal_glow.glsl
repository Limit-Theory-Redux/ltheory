#ifndef include_thermal_glow
#define include_thermal_glow

/* -- What a hot body shines like ---------------------------------------------------
   Planck's law at three wavelengths (650, 550 and 450 nm), so gas and metal pass
   through the right hues as they cool: blue-white, white, yellow, orange, a dull red,
   nothing. Its brightness rises more gently than the law's (which spans millions to
   one between a dull red and white heat) and levels off: what cools still shows beside
   what is hot, and white heat keeps its shapes.

   Usage: #include thermal_glow
     thermalGlow(kelvin)  the light of an opaque body at that temperature (0.7 at 3000 K in its red)
----------------------------------------------------------------------------- */

vec3 thermalGlow(float kelvin) {
  float t = max(kelvin, 300.0);
  // Planck's exponents, as they compare with the red's; the factors give a body its hue in the
  // picture's primaries. The eye is set for white at 8500 K: gas that burns at 3000 K is a deep orange to it.
  float x = 14388.0 / (t * 0.76);
  float red = 1.0 / (1.0 - exp(-x / 0.65));
  float green = 1.75 * exp(-0.2797 * x) / (1.0 - exp(-x / 0.55));
  float blue = 4.2 * exp(-0.6838 * x) / (1.0 - exp(-x / 0.45));
  float level = t / 3000.0;
  level *= level * level * level;
  vec3 light = vec3(red, green, blue) * (level / (1.0 + 0.22 * level));
  // The picture's grade pales what is bright: its hue is deepened by as much.
  return max(mix(vec3(dot(light, vec3(0.2126, 0.7152, 0.0722))), light, 1.45), vec3(0.0));
}

#endif
