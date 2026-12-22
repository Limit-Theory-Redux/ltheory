#ifndef include_planetgen_air
#define include_planetgen_air

/* -- A planet's air ------------------------------------------------------------------
   Single scattering through an exponential atmosphere (Rayleigh and Mie)
   along the view ray, in units of the planet's radius. The light's way in
   from the star is not marched: its optical depth is the Chapman function
   (Schüler's approximation), so a sample costs a few exp and sqrt, not a
   second loop. The planet's shadow darkens the air on the night side, eased
   a little past the terminator (twilight).

   Usage: #include math, then #include planetgen/air
----------------------------------------------------------------------------- */

// Optical depth, in scale heights at the ground's density, from height `h`
// (in scale heights) to space at the angle `cosChi` from the zenith; `X` is
// the planet's radius in scale heights. Below the horizon it grows without
// bound (the ray meets the ground): capped.
float pgChapman(float X, float h, float cosChi) {
  float c = sqrt(X + h);
  if (cosChi >= 0.0) return c / (c * cosChi + 1.0) * exp(-h);
  float x0 = sqrt(1.0 - cosChi * cosChi) * (X + h);
  float c0 = sqrt(x0);
  return min(2.0 * c0 * exp(min(X - x0, 60.0)) - c / (1.0 - c * cosChi) * exp(-h), 1.0e4);
}

float pgPhaseRayleigh(float mu) {
  return 3.0 / (16.0 * PI) * (1.0 + mu * mu);
}

// Cornette-Shanks: Henyey-Greenstein with a Rayleigh-like lobe
float pgPhaseMie(float mu, float g) {
  float g2 = g * g;
  return 3.0 / (8.0 * PI) * (1.0 - g2) * (1.0 + mu * mu)
       / ((2.0 + g2) * pow(1.0 + g2 - 2.0 * g * mu, 1.5));
}

// The light scattered toward the eye along `rd` from `ro` (both relative to
// the planet's centre, planet radius 1) by air up to radius `rAtmo`, for a
// star of 1 in direction `L`. `kR` and `kM` are the Rayleigh and Mie
// coefficients at the ground, `hR` and `hM` their scale heights, `g` the
// Mie asymmetry, `steps` the view samples. `transmit` is what gets through
// of what lies behind (the ground, or space).
vec3 pgAir(vec3 rd, vec3 ro, vec3 L, float rAtmo, vec3 kR, float kM, float hR, float hM,
           float g, int steps, out vec3 transmit) {
  transmit = vec3(1.0);
  float b = dot(ro, rd);
  float c = dot(ro, ro) - rAtmo * rAtmo;
  float d = b * b - c;
  if (d <= 0.0) return vec3(0.0);
  float sd = sqrt(d);
  float t0 = max(0.0, -b - sd), t1 = -b + sd;
  if (t1 <= 0.0) return vec3(0.0);
  float dp = b * b - (dot(ro, ro) - 1.0);
  if (dp > 0.0) {
    float tp = -b - sqrt(dp);
    if (tp > 0.0) t1 = min(t1, tp);
  }

  float dt = (t1 - t0) / float(steps);
  float odR = 0.0, odM = 0.0;
  vec3 sumR = vec3(0.0), sumM = vec3(0.0);
  float kMe = kM * 1.1; // Mie extinction: scattering plus a little absorption
  for (int i = 0; i < 64; i++) {
    if (i >= steps) break;
    vec3 p = ro + rd * (t0 + (float(i) + 0.5) * dt);
    float r = length(p);
    float h = max(r - 1.0, 0.0);
    float dR = exp(-h / hR) * dt, dM = exp(-h / hM) * dt;
    odR += 0.5 * dR; odM += 0.5 * dM;
    float cosChi = dot(p, L) / r;
    float sunR = hR * pgChapman(1.0 / hR, h / hR, cosChi);
    float sunM = hM * pgChapman(1.0 / hM, h / hM, cosChi);
    // The planet's shadow, soft over a little height (twilight)
    float toward = dot(p, L);
    float lit = toward >= 0.0 ? 1.0 : smoothstep(0.985, 1.01, length(p - L * toward));
    vec3 att = lit * exp(-(kR * (odR + sunR) + kMe * (odM + sunM)));
    sumR += dR * att;
    sumM += dM * att;
    odR += 0.5 * dR; odM += 0.5 * dM;
  }
  transmit = exp(-(kR * odR + kMe * odM));
  float mu = dot(rd, L);
  return sumR * kR * pgPhaseRayleigh(mu) + sumM * kM * pgPhaseMie(mu, g);
}

// Whether a planet of radius `r` seen from `dist` away is small on screen
// (about 75 pixels at 1080p): fine detail is lost there, so it is not drawn
bool pgFar(float r, float dist) {
  return r < 0.04 * dist;
}

// The air's view samples: few when it is small on screen
int pgAirSteps(float steps, bool far) {
  return int(far ? min(steps, 4.0) : steps);
}

// A planet's air as a recipe sets it: `atmoScale` the atmosphere's radius
// over the planet's, `tint` the Rayleigh colour ((1, 1, 1) a blue sky),
// `density` the air's thickness, `haze` the Mie (dust, smog) on top.
vec3 pgPlanetAir(vec3 rd, vec3 ro, vec3 L, float atmoScale, vec3 tint, float density,
                 float haze, int steps, out vec3 transmit) {
  float frac = (atmoScale - 1.0) / atmoScale;
  return pgAir(rd, ro, L, atmoScale, vec3(11.0, 26.0, 44.8) * tint * density, 5.0 * haze,
               0.1 * frac, 0.03 * frac, 0.76, steps, transmit);
}

#endif
