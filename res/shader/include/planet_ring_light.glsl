#ifndef include_planet_ring_light
#define include_planet_ring_light

/* -- The light a planet's ring leaves it ----------------------------------------------------------------
   The bands a ring lays across its planet, for all that lies in them: the ground (include/planet_surface), the rocks
   and the grass on it, and the clouds over it (light/clouds). After math and planet_material.
   - Its star's light comes through as the ring's optical depth lets it: next to none under a dense band, as under
     Saturn's B ring, whose shadow Cassini saw all but black (PIA08833).
   - A little more comes through scattered from particle to particle, the glow of the ring's unlit side
     (material/planetring): most through a ring of middling depth and bright particles, for a thin one scatters little
     and a dense one keeps it. As with the sky's, more of it than would really reach the ground.
   - The sky keeps most of its light, brighter than a real sky over so broad a band would be, so what lies in a band
     can still be seen. An airless world has only the ring's scattered light there, and the nebulae's.
----------------------------------------------------------------------------- */

#include planet_ring

// How much of the star's light white particles would scatter down to the planet, before the ring's own depth.
const float kRingScatter = 0.3;
// How much of the sky's light no ring takes.
const float kRingSkyKept = 0.65;

// What the ring leaves at `p` (from the planet's middle, world units) with the star along `L`: x of the star's light,
// y of the sky's. 1 without a ring.
vec2 ringLight(vec3 p, vec3 L) {
  if (ringOuter <= 0.0) return vec2(1.0);
  vec3 n = normalize(ringNormal);
  float Ln = dot(L, n);
  if (abs(Ln) < 1e-4) return vec2(1.0);
  float t = -dot(p, n) / Ln;
  if (t <= 0.0) return vec2(1.0);
  float x = (length(p + L * t) - ringInner) / (ringOuter - ringInner);
  if (x <= 0.0 || x >= 1.0) return vec2(1.0);
  ringSeedBits = floatBitsToUint(ringSeed);
  float fine;
  float tau = opticalDepth(x, 0.002, ringStructureSalt(), fine) * ringDepth;
  // The same slant floor as the ring's own lighting (it has a thickness).
  float direct = exp(-tau / sqrt(Ln * Ln + 0.04));
  float scattered = kRingScatter * ringAlbedo * (1.0 - exp(-tau)) * exp(-0.35 * tau);
  return vec2(direct + scattered * (1.0 - direct), mix(direct, 1.0, kRingSkyKept));
}

#endif
