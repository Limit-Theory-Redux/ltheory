#ifndef include_strike
#define include_strike

/* -- The light of a storm's discharge on the gas round it -------------------------------
   The includer declares:
     vec4 strikePath[6]   the channel of the discharge that flashes now, camera-relative; w
                          how bright each point of it is
     vec4 strikeLook      x which storm it is in (-1: none), y how far its light reaches
                          (world units)
----------------------------------------------------------------------------- */

const float STORM_CLEAR = 0.6;   // how much of a storm's extinction the light seen meets

// How strongly it lights the gas at camera-relative p, for a sample `across` long: from the nearest
// of its channel, as a place's light is that part's.
float strikeAt(vec3 p, float across) {
  float best = 0.0, soft = 0.25 * across / strikeLook.y;
  for (int i = 0; i < 5; i++) {
    vec3 a = strikePath[i].xyz, d = strikePath[i + 1].xyz - a;
    float s = clamp(dot(p - a, d) / max(dot(d, d), 1e-12), 0.0, 1.0);
    float x = length(p - a - d * s) / strikeLook.y;
    best = max(best, mix(strikePath[i].w, strikePath[i + 1].w, s) * exp(-x) / (x * x + soft * soft + 0.0625));
  }
  return best;
}

#endif
