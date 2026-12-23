#ifndef include_star_surface
#define include_star_surface

/* -- A star's surface ---------------------------------------------------------------
   What a star's photosphere is made of, as temperatures: its light follows from them
   (`lightAt`, Planck's law), so whatever is cooler is darker and redder by the right
   amount, on a red dwarf far more than on a blue star.
   Needs planet_detail (gradNoise, cellHash, detailFade).
------------------------------------------------------------------------------------ */

float sq(float x) { return x * x; }

// Planck's law at 610, 550 and 465 nm (each up to a constant).
vec3 planck(float kelvin) { return 1.0 / (exp(vec3(23587.0, 26160.0, 30942.0) / kelvin) - 1.0); }

// The light of gas at `kelvin` on a star whose mean surface, at `mean`, shines `ref`. Below LEAST the law
// grows too steep to show: the coolest bodies keep the contrast they would have there.
vec3 lightAt(float kelvin, float mean, vec3 ref) {
  const float LEAST = 1500.0;
  float lift = max(LEAST / mean, 1.0);
  return ref * planck(max(kelvin * lift, 300.0)) / planck(mean * lift);
}

// The temperature seen where the surface's normal is `mu` (a cosine) off the eye, over the one seen looking
// straight down (Eddington's grey atmosphere): at a slant the light comes from higher, cooler layers.
float limbTemp(float mu, float limb) { return pow(0.6 * (mu + 0.6667), 0.25 * limb); }

float surfaceFbm(vec3 p, int octaves, uint salt) {
  float a = 0.0, w = 0.5;
  for (int i = 0; i < octaves; ++i) {
    a += w * gradNoise(p, salt + uint(i));
    p = p * 2.03 + 11.3;
    w *= 0.5;
  }
  return a;
}

vec3 surfaceWarp(vec3 p, uint salt) {
  return vec3(gradNoise(p, salt), gradNoise(p + 5.0, salt), gradNoise(p + 9.0, salt));
}

// Convection cells: the distance to the nearest cell's centre and to the second nearest, each centre
// wandering slowly.
vec2 cellsAt(vec3 p, float t, uint salt) {
  vec3 f = floor(p);
  float d1 = 1e9, d2 = 1e9;
  for (int i = 0; i < 27; ++i) {
    vec3 c = f + vec3(float(i % 3), float((i / 3) % 3), float(i / 9)) - 1.0;
    vec3 h = cellHash(c, salt);
    float d = length(p - (c + 0.5 + 0.38 * sin(t * (0.6 + h) + 6.2832 * h)));
    if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
  }
  return vec2(d1, d2);
}

// How a granule's temperature lies about the mean: -1 in the dark lanes where the gas sinks, 0.5 in the
// middles where it rises. `freq` cells a radian; faded out where a pixel covers a cell.
float granuleHeat(vec3 P, float freq, float t, uint salt, float foot) {
  float seen = detailFade(foot, freq);
  if (seen <= 0.0) return 0.0;
  // Their walls bent, at their own size and finer: no two alike and none straight
  vec3 q = P * freq;
  q += 0.45 * surfaceWarp(q * 0.7, salt + 21u);
  q += 0.13 * surfaceWarp(q * 2.3, salt + 22u);
  vec2 c = cellsAt(q, t, salt);
  float edge = c.y - c.x;
  float lane = 1.0 - smoothstep(0.0, 0.42, edge + 0.10 * gradNoise(q * 3.1 + 7.0, salt + 24u));
  float dome = smoothstep(0.05, 0.6, edge);
  float each = gradNoise(q * 0.9 + 3.0, salt + 23u);
  float grain = gradNoise(P * freq * 3.1, salt + 3u) * detailFade(foot, freq * 3.1);
  return seen * (0.45 * dome - 0.18 - 0.85 * lane * lane + 0.45 * each * dome + 0.30 * grain);
}

// The bright network between wide, shallow flows, `freq` of them a radian: 0 in their middles .. 1 on their
// torn rims.
float networkAt(vec3 P, float freq, uint salt, float foot) {
  vec3 q = P * freq + 0.6 * surfaceWarp(P * freq * 0.45, salt);
  float ridge = abs(gradNoise(q, salt + 3u) + 0.45 * gradNoise(q * 2.3 + 5.0, salt + 4u));
  // In grains, not lines
  float grains = 0.9 * gradNoise(q * 4.3, salt + 5u) * detailFade(foot, freq * 4.3)
    + 0.8 * gradNoise(q * 11.0, salt + 6u) * detailFade(foot, freq * 11.0);
  float rim = 1.0 - smoothstep(0.0, 0.5, ridge + 0.25 * grains);
  return mix(0.3, rim * max(0.75 + grains, 0.0), detailFade(foot, freq * 1.6));
}

const int kSpotGroups = 14;
const int kSpotsInGroup = 7;

// Spot groups on either side of the equator, `count` of them, the largest `size` radians: a leading spot, a
// trailing one and pores strewn between. x: how dark (0 none, 0.5 a penumbra, 1 an umbra), y: how much of
// an active region is here.
vec2 spotGroups(vec3 P, float count, float size, uint salt, float foot) {
  float dark = 0.0, active_ = 0.0;
  for (int i = 0; i < kSpotGroups; ++i) {
    if (float(i) >= count) break;
    vec3 h = cellHash(vec3(float(i), 3.0, 1.0), salt), h2 = cellHash(vec3(float(i), 5.0, 2.0), salt);
    float lon = h.x * 6.2832, lat = (h.y < 0.5 ? -1.0 : 1.0) * mix(0.09, 0.55, h2.x);
    vec3 m = vec3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon));
    float R = size * mix(0.35, 1.0, h.z * h.z);
    vec3 d = P - m;
    if (dot(d, d) > 64.0 * R * R || dot(P, m) < 0.0) continue;
    vec3 east = normalize(cross(vec3(0.0, 1.0, 0.0), m)), north = cross(m, east);
    vec2 q = mat2(0.97, 0.24, -0.24, 0.97) * (vec2(dot(d, east), dot(d, north)) / R);
    // Their outlines torn, no two alike
    vec3 torn = vec3(q * 0.9, float(i) * 3.7);
    q += 0.34 * vec2(gradNoise(torn, salt + 35u), gradNoise(torn + 7.0, salt + 35u))
       + 0.16 * vec2(gradNoise(torn * 3.1, salt + 36u), gradNoise(torn * 3.1 + 7.0, salt + 36u));
    active_ = max(active_, exp(-0.06 * dot(q, q)));
    for (int k = 0; k < kSpotsInGroup; ++k) {
      vec3 g = cellHash(vec3(float(i), float(k), 9.0), salt);
      vec2 c = k == 0 ? vec2(1.7, 0.1) : (k == 1 ? vec2(-1.6, -0.2) : vec2(mix(-3.2, 2.6, g.x), (g.y - 0.5) * 1.9));
      float r = k == 0 ? 1.0 : (k == 1 ? 0.35 + 0.45 * h2.y : 0.08 + 0.2 * g.z * g.z);
      vec2 s = (q - c) / r;
      float l = length(s);
      if (l > 1.6 || l < 1e-5) continue;
      vec2 ring = s / l;
      float which = float(i * kSpotsInGroup + k);
      l += 0.16 * gradNoise(vec3(ring * 1.6, which), salt + 31u)
        + 0.07 * gradNoise(vec3(ring * 5.0, which), salt + 32u);
      if (k > 1) {
        dark = max(dark, 0.85 * (1.0 - smoothstep(0.7, 1.1, l)));
        continue;
      }
      // The penumbra's filaments run out from the umbra
      float fibril = (0.65 - 2.0 * abs(gradNoise(vec3(ring * 15.0, l * 2.2 + which), salt + 33u)))
        * detailFade(foot, 15.0 / (R * r));
      float penumbra = 1.0 - smoothstep(0.93, 1.02, l + 0.10 * fibril);
      float umbra = 1.0 - smoothstep(0.42, 0.56, l + 0.13 * fibril);
      float dots = max(gradNoise(vec3(s * 9.0, which), salt + 34u), 0.0) * detailFade(foot, 9.0 / (R * r));
      dark = max(dark, max(penumbra * (0.46 - 0.34 * fibril), umbra * (1.0 - 0.18 * dots)));
    }
  }
  return vec2(clamp(dark, 0.0, 1.0), active_);
}

// The clouds of a brown dwarf over the direction `P`: 0 a gap down to hotter gas .. 1 thick cloud. Bands,
// torn finer along themselves, mottled over the poles, with a few long-lived oval storms.
float dwarfClouds(vec3 P, float bands, float t, uint salt) {
  float wave = 0.055 * surfaceFbm(P * vec3(2.2, 5.0, 2.2) + vec3(t * 0.01, 0.0, 0.0), 4, salt + 2u);
  float y = P.y + wave;
  float band = gradNoise(vec3(0.3, y * bands * 0.6, 0.7), salt + 3u)
    + 0.6 * gradNoise(vec3(4.3, y * bands * 1.45, 0.7), salt + 4u);
  float torn = surfaceFbm(P * vec3(7.0, 34.0, 7.0) + vec3(0.0, 3.0 * wave, 0.0), 5, salt + 5u);
  float mottled = surfaceFbm(P * 9.0, 5, salt + 6u);
  float cloud = smoothstep(-0.55, 0.55, mix(band + 0.55 * torn, 1.4 * mottled, smoothstep(0.55, 0.85, abs(y))));
  for (int i = 0; i < 4; ++i) {
    vec3 h = cellHash(vec3(float(i), 1.0, 4.0), salt);
    float lat = (h.y - 0.5) * 1.3, lon = h.x * 6.2832;
    vec3 m = vec3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon));
    float r = length((P - m) / vec3(0.17, 0.065, 0.17)) / (0.6 + h.z);
    if (r < 2.0) cloud = mix(cloud, 0.5 + 0.5 * sin(r * 7.0 + 2.0 * torn), 0.75 * exp(-r * r * 0.9));
  }
  return cloud;
}

// How far a swollen star's thin outer layers reach over its limb toward `q` (radii), for its `envelope`
// 0..1: lumpy, as its huge cells lift them.
float envelopeDepth(vec3 q, float envelope, uint salt) {
  return 0.07 * envelope * max(1.0 + 1.6 * surfaceFbm(q * 1.6 + 3.0, 3, salt + 60u), 0.25);
}

// The share of the light behind it that the dust a swollen star has thrown off takes, in front of the ray
// whose closest approach is `closest` (radii).
vec3 envelopeDust(vec3 closest, float envelope, uint salt) {
  float front = smoothstep(0.05, 0.5, surfaceFbm(closest * 1.1 + 31.0, 4, salt + 42u) - 0.02);
  return exp(-vec3(1.2, 2.0, 3.1) * smoothstep(0.4, 1.0, envelope) * front);
}

#endif
