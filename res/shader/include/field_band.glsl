#ifndef include_field_band
#define include_field_band

/* -- An asteroid field's band ------------------------------------------------------
   How dense a ring's or belt's band is at a point, 0..1, laid out as its rocks are
   (AsteroidBeltRenderer.generateBeltAsteroids; AsteroidFieldSystem.bandDensity in
   Lua): a triangle across the band's width and a gaussian across its plane, of
   sigma `sigma` (AsteroidBeltData:getSigma: a belt's 8% of its width, a planetary
   ring's its own few km). `q` is the point relative to the field's origin, `n` its
   plane's normal, `radius` the band's mid radius and `halfWidth` half its width.
----------------------------------------------------------------------------- */
float fieldBand(vec3 q, vec3 n, float radius, float halfWidth, float sigma) {
  float h = dot(q, n);
  float r = length(q - h * n);
  float across = 1.0 - abs(r - radius) / halfWidth;
  if (across <= 0.0) return 0.0;
  return across * exp(-0.5 * (h * h) / (sigma * sigma));
}

#endif
