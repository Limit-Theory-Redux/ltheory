#include fragment
#include fog
#include math
#include draw_block

/* -- A gate's guidance --------------------------------------------------------------
   The holographic approach of a working gate (GateGuideSystem), on a mesh of ribbons
   (vertex/wvp) in mouth radii: the mouth at the origin, +z along the approach.
   Soft across each ribbon, as bright as its kind (uv.x: the beacons' rings brightest),
   with bands of light running in toward the mouth, a faint flicker of scan lines,
   fading out at the mouth, at the funnel's far end and near the eye (a ship flying
   through it is not dazzled). Drawn additively.
   drawUser[0]: rgb colour, w strength
   drawUser[1]: x the funnel's far end (mouth radii), y a mouth radius (world units),
                z seconds (wrapped)
----------------------------------------------------------------------------- */

#define color (drawUser[0].xyz)
#define strength (drawUser[0].w)
#define zEnd (drawUser[1].x)
#define mouthRadius (drawUser[1].y)
#define time (drawUser[1].z)

in vec3 objPos;

void main() {
  float z = objPos.z;
  // Soft across the ribbon.
  float across = 1.0 - abs(uv.y * 2.0 - 1.0);
  float soft = smoothstep(0.0, 0.7, across);
  // Bands running in toward the mouth, about one a mouth radius apart.
  float phase = fract(z * 0.9 + time * 0.55);
  float band = pow(1.0 - phase, 6.0);
  // A faint flicker of scan lines along the approach.
  float scan = 0.85 + 0.15 * sin(z * 60.0 - time * 9.0);
  // Faded at the mouth and at the far end, and near the eye.
  float ends = smoothstep(0.0, 0.35, z) * (1.0 - smoothstep(zEnd - 0.5, zEnd, z));
  float eyeFade = smoothstep(0.1, 0.8, length(pos) / max(mouthRadius, 1e-6));
  float k = uv.x * (0.35 + 1.4 * band) * scan * soft * ends * eyeFade * strength;
  vec3 c = color * k * 0.6;
  outColor = vec4(applyFogLight(c, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
