#ifndef include_planet_shade
#define include_planet_shade

/* -- What of a planet's own stands between its ground and its star ---------------------------------------
   Its ring's shadow and its volcanoes' ash: the ground (include/planet_surface) and the rocks on it
   (material/planet_rock) lie in the same. After math, noise, planet_detail and planet_material.
----------------------------------------------------------------------------- */

#include volcano
#include planet_ring

// The sunlight left past the planet's ring: the ray from this point toward the
// sun against the ring plane, through the ring's optical depth where it hits
// (the dark bands a ring lays across its planet).
float ringTransmittance(vec3 p, vec3 L) {
  if (ringOuter <= 0.0) return 1.0;
  vec3 n = normalize(ringNormal);
  float Ln = dot(L, n);
  if (abs(Ln) < 1e-4) return 1.0;
  float t = -dot(p, n) / Ln;
  if (t <= 0.0) return 1.0;
  float x = (length(p + L * t) - ringInner) / (ringOuter - ringInner);
  if (x <= 0.0 || x >= 1.0) return 1.0;
  ringSeedBits = floatBitsToUint(ringSeed);
  float fine;
  float tau = opticalDepth(x, 0.002, ringStructureSalt(), fine) * ringDepth;
  // The same slant floor as the ring's own lighting (it has a thickness).
  return exp(-tau / sqrt(Ln * Ln + 0.04));
}

// The ash over `p` from the active volcanoes at time `t`: x its density, y how much of it its vent lights
// from below; `fine` (0..1) adds its finer billows. Under air, a column over each vent blown downwind into
// a plume that widens and billows; under none, an umbrella that falls back round the vent. Each eruption
// waxes and wanes on its own.
vec2 ashAt(vec3 p, float t, float fine) {
  vec2 ash = vec2(0.0);
  int n = volcanoCount(volcanoes);
  for (int i = 0; i < kVolcanoes; ++i) {
    if (i >= n) break;
    vec4 v = volcanoAt(i, seed);
    if (dot(p, v.xyz) < 0.93) continue;
    vec2 l = volcanoLocal(p, v.xyz);
    float salt = float(i) * 3.7;
    float pulse = 0.6 + 0.4 * sin(t * 0.02 + salt * 1.9);
    float vent = exp(-dot(l, l) / pow2(0.25 * v.w));
    float plume;
    if (air > 0.02) {
      // The prevailing wind, east or west, turned a little at each vent.
      float wind = (noise(vec4(v.xyz, seed + 5.0)) > 0.5 ? 0.0 : PI)
                 + 0.6 * (noise(vec4(v.xyz, seed + 6.0)) - 0.5);
      vec2 dir = vec2(cos(wind), sin(wind));
      float x = dot(l, dir), y = dot(l, vec2(-dir.y, dir.x));
      float reach = 0.15 + 0.3 * pulse;
      float width = 0.25 * v.w + 0.4 * max(x, 0.0);
      float along = smoothstep(-0.2 * v.w, 0.2 * v.w, x) * pow(saturate(1.0 - x / reach), 1.5);
      vec3 q = vec3((x - t * 0.0004) / max(width, 1e-3) * 1.5, y / max(width, 1e-3) * 1.5, salt);
      float billow = 0.6 * smoothNoise(q * 2.0) + 0.4 * smoothNoise(q * 5.0 + 7.0);
      // Its finer billows, where the pixel is small enough to hold them.
      if (fine > 0.0) billow += fine * 0.25 * gradNoise(q * 14.0, uint(i) + 100u);
      plume = along * exp(-pow2(y / width)) * (0.8 + 1.4 * billow);
    } else {
      float r = length(l) / (v.w * (0.9 + 0.5 * pulse));
      plume = 0.6 * exp(-pow2((r - 1.0) / 0.18)) + 0.3 * (1.0 - smoothstep(0.0, 1.0, r));
    }
    ash.x = max(ash.x, saturate((plume + vent) * (0.4 + 0.6 * pulse)));
    ash.y = max(ash.y, vent * pulse);
  }
  return ash;
}

// The star's light left by its ash (`ashAt`), `here` the ash over a point and `toward` the density a little way toward
// the star: denser ash there casts its shade, but where the point's own ash is what is seen.
float ashShade(vec2 here, float toward) {
  return 1.0 - 0.6 * toward * (1.0 - here.x);
}

#endif
