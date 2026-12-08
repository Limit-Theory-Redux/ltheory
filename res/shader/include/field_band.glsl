#ifndef include_field_band
#define include_field_band

/* -- An asteroid field's band ------------------------------------------------------
   How dense a ring's or belt's band is at a point, 0..1, laid out as its rocks are
   (AsteroidBeltRenderer.generateBeltAsteroids; AsteroidFieldSystem.bandDensity in
   Lua): a triangle across the band's width and a gaussian across its plane, with
   a sigma of 8% of the width. `q` is the point relative to the field's origin,
   `n` its plane's normal, `radius` the band's mid radius and `halfWidth` half its
   width.
----------------------------------------------------------------------------- */
float fieldBand(vec3 q, vec3 n, float radius, float halfWidth) {
  float h = dot(q, n);
  float r = length(q - h * n);
  float across = 1.0 - abs(r - radius) / halfWidth;
  if (across <= 0.0) return 0.0;
  float sigma = 0.16 * halfWidth;
  return across * exp(-0.5 * (h * h) / (sigma * sigma));
}

#endif
