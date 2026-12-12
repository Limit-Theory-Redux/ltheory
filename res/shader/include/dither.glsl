#ifndef include_dither
#define include_dither

/* -- Dither (fragment) ------------------------------------------------------------
   A pixel's dither value, 0 to 1: interleaved gradient noise, even over the screen
   and still from frame to frame. A fade keeps the pixels under its share (`fade`,
   and the asteroid fields' level-of-detail cross-fade).
----------------------------------------------------------------------------- */

float ditherAt(vec2 fragCoord) {
  return fract(52.9829189 * fract(dot(fragCoord, vec2(0.06711056, 0.00583715))));
}

#endif
