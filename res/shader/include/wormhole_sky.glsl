#ifndef include_wormhole_sky
#define include_wormhole_sky

/* -- A wormhole's throat seen from the lane (ai/inter-system-travel.md, 3.6) -----------------------
   What the eye sees looking along direction `d` (unit) when a wormhole's throat lies ahead along +z
   with the angular radius `throat` (radians):

   - outside it, the sky the ship came from (the includer's, `WORMHOLE_ORIGIN_SKY`), lensed: a star at the angle b from the throat is seen
     where b = theta - E^2 / theta puts it (E the Einstein angle, a little past the throat's rim), so
     the stars crowd into a bright ring round the rim and those behind the throat show mirrored round
     it; they streak outward the faster the ship closes in (`streak`);
   - round the rim, a thin ring of light and a disc of gas swirling round the throat in the travel
     drive's colours, brighter on the side that turns toward the eye;
   - inside it, the destination's sky, everything of it squeezed into the disc (the middle is what
     lies ahead, the rim what lies behind), its star in the middle.

   Usage: #include wormhole_sky
     wormholeSky(d, throat, t, streak, seeds, star) -> HDR colour
       t       seconds (the gas turns, the stars stream)
       streak  0..1 how fast the stars stream past
       seeds   x: the origin sky's, y: the destination's
       star    rgb: the destination star's colour, a: its brightness
----------------------------------------------------------------------------- */

#include math

float wsHash31(vec3 p) {
  p = fract(p * vec3(0.1031, 0.1030, 0.0973));
  p += dot(p, p.yxz + 33.33);
  return fract((p.x + p.y) * p.z);
}

vec3 wsHash33(vec3 p) {
  p = fract(p * vec3(0.1031, 0.1030, 0.0973));
  p += dot(p, p.yxz + 33.33);
  return fract((p.xxy + p.yxx) * p.zyx);
}

float wsNoise(vec3 p) {
  vec3 i = floor(p);
  vec3 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(wsHash31(i), wsHash31(i + vec3(1, 0, 0)), f.x),
                 mix(wsHash31(i + vec3(0, 1, 0)), wsHash31(i + vec3(1, 1, 0)), f.x), f.y),
             mix(mix(wsHash31(i + vec3(0, 0, 1)), wsHash31(i + vec3(1, 0, 1)), f.x),
                 mix(wsHash31(i + vec3(0, 1, 1)), wsHash31(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float wsFbm(vec3 p) {
  float v = 0.0;
  float a = 0.5;
  for (int k = 0; k < 4; k++) {
    v += a * wsNoise(p);
    p = p * 2.02 + vec3(1.7, 9.2, 3.1);
    a *= 0.5;
  }
  // What the finer octaves left out would add on average.
  return v + 0.5 * a;
}

// The colour of a star by its hash: mostly white and blue-white, some yellow and orange.
vec3 wsStarColor(float h) {
  if (h < 0.45) return vec3(0.85, 0.92, 1.0);
  if (h < 0.70) return vec3(0.65, 0.78, 1.0);
  if (h < 0.88) return vec3(1.0, 0.92, 0.75);
  return vec3(1.0, 0.7, 0.5);
}

// One layer of stars on the sky: a star in some of the cells a grid of `k` cells a radian lays over
// the direction, sharper the smaller `size`.
vec3 wsStarLayer(vec3 d, float k, float density, float size, float seed) {
  vec3 p = d * k + seed;
  vec3 cell = floor(p);
  vec3 h = wsHash33(cell);
  if (h.x > density) return vec3(0.0);
  vec3 at = cell + 0.25 + 0.5 * wsHash33(cell + 7.3);
  float dist = length(p - at);
  float mag = pow(h.y, 6.0) * 6.0 + 0.25;
  return wsStarColor(h.z) * mag * exp(-dist * dist / (size * size));
}

// The stars of a sky: three layers.
vec3 wsStars(vec3 d, float seed) {
  vec3 col = wsStarLayer(d, 70.0, 0.30, 0.10, seed);
  col += wsStarLayer(d, 160.0, 0.35, 0.09, seed + 11.0);
  col += wsStarLayer(d, 360.0, 0.40, 0.08, seed + 23.0) * 0.7;
  return col;
}

// A sky's faint band of nebula.
vec3 wsNebula(vec3 d, float seed, vec3 tint) {
  float band = wsFbm(d * 2.2 + seed * 0.37);
  float across = dot(d, normalize(vec3(0.3, 1.0, 0.2) + 0.2 * sin(seed)));
  float lane = exp(-across * across * 6.0);
  return tint * smoothstep(0.45, 0.85, band) * lane * 0.18;
}

// A sky: its stars and its nebula.
vec3 wsSky(vec3 d, float seed, vec3 tint) {
  return wsStars(d, seed) + wsNebula(d, seed, tint);
}

// The sky the ship came from, at `d` in the throat's frame: the includer's own when it defines
// `WORMHOLE_ORIGIN_SKY(d, seed)` (the game's skybox, its nebula with these stars over it), else a
// made-up one. What streaks as the ship closes in is looked up along each streak (`wsOriginSky`); the
// made-up nebula is too smooth for a streak to show, so it is worked out once a pixel (`wsOriginGlow`).
vec3 wsOriginSky(vec3 d, float seed) {
#ifdef WORMHOLE_ORIGIN_SKY
  return WORMHOLE_ORIGIN_SKY(d, seed);
#else
  return wsStars(d, seed);
#endif
}

vec3 wsOriginGlow(vec3 d, float seed) {
#ifdef WORMHOLE_ORIGIN_SKY
  return vec3(0.0);
#else
  return wsNebula(d, seed, vec3(0.35, 0.3, 0.6));
#endif
}

// Stars the ship flies through, along +z at `speed` (layers a second): planes of stars come from far
// ahead (out of the throat), rush outward past the eye and are recycled, each drawn as the short streak
// it moved along in a moment, longer the nearer and the faster it is.
vec3 wsFlyingStars(vec3 d, float t, float speed, float seed) {
  if (d.z <= 0.02) return vec3(0.0);
  vec2 u = d.xy / d.z;
  vec3 col = vec3(0.0);
  const int LAYERS = 7;
  const float DENSITY = 12.0;
  for (int i = 0; i < LAYERS; i++) {
    // 1 far ahead, falling to 0 as the plane reaches the eye.
    float f = fract(float(i) / float(LAYERS) - t * speed);
    float z = mix(0.035, 1.0, f);
    float zPrev = z + 0.05 + speed * 0.12;
    vec2 q = u * z * DENSITY;
    vec2 cell = floor(q);
    vec3 h = wsHash33(vec3(cell, float(i) * 17.0 + floor(t * speed + float(i) / float(LAYERS)) * 3.0 + seed));
    if (h.x > 0.14) continue;
    vec2 star = (cell + 0.15 + 0.7 * h.yz) / DENSITY;
    vec2 now = star / z;
    vec2 before = star / zPrev;
    vec2 ab = now - before;
    float k = clamp(dot(u - before, ab) / max(dot(ab, ab), 1e-9), 0.0, 1.0);
    float dist = length(u - (before + ab * k));
    float width = 0.0009 + 0.0014 * (1.0 - f);
    // Brighter toward its head, fading in far away and out as it passes.
    float b = exp(-dist * dist / (width * width)) * (0.35 + 0.65 * k);
    b *= smoothstep(1.0, 0.75, f) * smoothstep(0.0, 0.06, f) * (0.3 + 1.4 * (1.0 - f)) * (0.4 + 0.6 * h.z);
    col += wsStarColor(h.y) * b;
  }
  return col;
}

// The direction at the angle `a` from +z, at the azimuth `phi`.
// The direction at the angle `a` from +z, at the azimuth whose cosine and sine are `c` and `s`.
vec3 wsDirCS(float a, float c, float s) {
  float sa = sin(a);
  return vec3(sa * c, sa * s, cos(a));
}

vec3 wsDir(float a, float phi) {
  float s = sin(a);
  return vec3(s * cos(phi), s * sin(phi), cos(a));
}

vec3 wormholeSky(vec3 d, float throat, float t, float streak, vec2 seeds, vec4 star, float jitter) {
  float theta = acos(clamp(d.z, -1.0, 1.0));
  float phi = atan(d.y, d.x);
  vec3 col = vec3(0.0);
  float rim = max(throat, 1e-4);

  if (theta >= rim) {
    // The origin's sky, lensed; streaked outward as the ship closes in (a few looks back along the
    // streak, fading).
    float einstein = rim * 1.08;
    float beta = theta - einstein * einstein / theta;
    float ph = beta < 0.0 ? phi + 3.14159265 : phi;
    float b = abs(beta);
    float len = streak * (0.02 + 0.25 * b);
    vec3 sky = vec3(0.0);
    float wsum = 0.0;
    float cph = cos(ph), sph = sin(ph);
    // Samples back along the streak, each pixel's set shifted by its own jitter: a smooth trail, not
    // a row of dots. A streak too short to see is one sample.
    int samples = len < 1e-4 ? 1 : 8;
    for (int i = 0; i < 8; i++) {
      if (i >= samples) break;
      float f = (float(i) + jitter) / float(samples);
      float w = 1.0 - f;
      sky += wsOriginSky(wsDirCS(max(b - len * f, 0.0), cph, sph), seeds.x) * w;
      wsum += w;
    }
    // The nebula where a streak's light gathers on average, a third of the way along it.
    vec3 glow = wsOriginGlow(wsDirCS(max(b - len * (samples > 1 ? 0.33 : 0.0), 0.0), cph, sph), seeds.x);
    col = (sky / wsum + glow) * (1.0 + 2.0 * streak);
    // Lensing brightens what crowds against the rim.
    col *= 1.0 + 1.5 * exp(-(theta - rim) / (rim * 0.15));
  } else {
    // The destination's sky squeezed into the throat: its middle what lies ahead, its rim behind.
    float u = theta / rim;
    float a = pow(u, 0.75) * 3.0;
    vec3 sd = wsDir(a, phi);
    col = wsSky(sd, seeds.y, star.rgb * 0.9) * 1.8;
    // Its star in the middle, and the light it throws into the throat.
    col += star.rgb * star.a * (exp(-a * a * 400.0) * 10.0 + exp(-a * 3.0) * 0.5);
    // Darker toward the rim, where the light comes from behind the destination.
    col *= mix(1.0, 0.45, smoothstep(0.65, 1.0, u));
  }

  // The disc of gas round the throat: swirling, falling off outward, brighter on the side that
  // turns toward the eye.
  float r = theta / rim;
  if (r > 0.92 && r < 3.5) {
    // Inner gas turns faster; the log spiral winds it into arms.
    float spin = t * 0.6 / pow(r, 1.5);
    float ang = phi - spin + log(r) * 2.4;
    vec3 q = vec3(cos(ang) * 2.0, sin(ang) * 2.0, r * 3.0);
    float g = wsFbm(q + vec3(0.0, 0.0, -t * 0.15) + seeds.x);
    float fine = wsFbm(q * 3.0 + 4.0 + seeds.y);
    float body = smoothstep(0.9, 1.08, r) * exp(-(r - 1.0) * 1.9);
    float doppler = 1.0 + 0.75 * cos(phi - 0.6);
    vec3 hot = vec3(0.75, 0.9, 1.6);
    vec3 cool = mix(vec3(0.2, 0.35, 1.4), vec3(0.9, 0.3, 1.4), smoothstep(0.35, 0.7, fine));
    vec3 gas = mix(cool, hot, exp(-(r - 1.0) * 6.0));
    col += gas * body * doppler * (0.4 + 1.4 * g * g) * (0.6 + 0.6 * fine);
  }

  // The stars the ship flies through, out of the throat and past the eye.
  if (theta > rim) {
    col += wsFlyingStars(d, t, 0.12 + 0.55 * streak, seeds.x) * smoothstep(rim, rim * 1.6, theta);
  }

  // The ring of light at the rim, and a fainter one just outside it.
  float w = rim * 0.025 + 0.0015;
  col += vec3(0.85, 0.95, 1.6) * exp(-pow2((theta - rim) / w)) * 3.0;
  col += vec3(0.6, 0.7, 1.4) * exp(-pow2((theta - rim * 1.06) / (w * 2.0))) * 0.6;
  return col;
}

#endif
