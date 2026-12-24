#ifndef include_cloud_screen
#define include_cloud_screen

/* -- The clouds' target (light/clouds) ----------------------------------------------
   How the marched clouds are kept: rgb their light toward the eye, a what they let through, `kOpenSky` more in
   the texels whose ray meets nothing. A pixel takes the four texels round it, but only those of its own kind
   (sky or ground), so neither lends the other its clouds along the horizon.
----------------------------------------------------------------------------- */

const float kOpenSky = 2.0;

// Whether a texel's ray meets nothing.
bool cloudOpen(vec4 texel) { return texel.a > 1.5; }

// What the texel holds, its flag taken off.
vec4 cloudTexel(vec4 texel) { return cloudOpen(texel) ? vec4(texel.rgb, texel.a - kOpenSky) : texel; }

#endif
