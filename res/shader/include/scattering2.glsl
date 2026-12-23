#ifndef common_scattering2
#define common_scattering2

#define iSteps 16
#define jSteps 4
#define CLOUDS_ENABLED 0

#include math


vec2 rsi(vec3 ro, vec3 rd, float sr) {
  float a = dot(rd, rd);
  float b = 2.0 * dot(rd, ro);
  float c = dot(ro, ro) - (sr * sr);
  float d = (b*b) - 4.0*a*c;
  if (d <= 0.0) return vec2(1e5,-1e5);
  return vec2(
    (-b - sqrt(d))/(2.0*a),
    (-b + sqrt(d))/(2.0*a)
  );
}

// The cloud code needs `uniform sampler3D cloudNoise` from the including
// shader (group 1) when enabled.
#if CLOUDS_ENABLED
float getClouds(vec3 p, float h, float dist) {
  float base = 0.0;
  base = texture(cloudNoise, 1.7 * p.xyz + vec3(355)).x;
  base = max(base, texture(cloudNoise, 3.9 * p.xyz + vec3(1.333)).x);
  base = 1.0 - exp(-pow2(1.5 * max(0.0, base - 0.3)));
  float thresh = texture(cloudNoise, 11.0 * p.yxz + vec3(113)).x;
  float s2 = 0;
  s2 = texture(cloudNoise, 12.77 * p.xyz + vec3(113)).x;
  s2 += texture(cloudNoise, 128.0 * p.zyx + vec3(999.0)).x;
  s2 = pow4(s2);
  base = pow4(4.0 * base);
  float hMask = 1.0;
  float d = 0.0;
  d += base;
  d *= s2;
  d *= sqrt(smoothstep(1.0, 0.0, h / 0.0020 - 1.0));
  d *= sqrt(smoothstep(0.0, 1.0, h / 0.0005 - 1.0));
  d = saturate(d);
  return d;
}

vec4 integrateClouds(
  vec3 rd,
  vec3 ro,
  vec3 dSun,
  float iSun,
  float rPlanet,
  vec3 kRlh)
{
  const int cloudSteps = 32;
  const int cloudStepsSecondary = 1;

  vec3 color = vec3(0.0);
  float visibility = 1.0;

  /* TODO : Optimize by intersecting against bottom cloud layer. */
  vec2 tAtmo = rsi(ro, rd, rPlanet * (1.004));
  if (tAtmo.y < tAtmo.x)
    return vec4(0.0, 0.0, 0.0, 0.0);
  vec2 tPlanet = rsi(ro, rd, rPlanet);
  tAtmo.x = max(0.0, tAtmo.x);
  if (tPlanet.x < tPlanet.y && tPlanet.y > 0.0)
    tAtmo.y = min(tAtmo.y, tPlanet.x);

  /* Primary ray. */
  float iT = 0;
  float stepSize = (tAtmo.y - tAtmo.x) / float(cloudSteps);
  float stepWeight = 1.0 / ((tAtmo.y - tAtmo.x) * float(cloudSteps));
  float rdNoise = noise(rd);
  float t = tAtmo.x + rdNoise * stepSize;
  for (int i = 0; i < cloudSteps; i++) {
    if (t >= tAtmo.y || visibility < 0.1)
      break;
    vec3 p = ro + rd * t;
    float h = length(p) - rPlanet;
    float d = getClouds(p, h, tAtmo.x);

    if (d > 0.3) {
      vec3 c = mix(vec3(1.0, 0.95, 0.8), vec3(0.25, 0.3, 0.35), d);
      float NL = dot(normalize(p), -dSun);
      float phase = mix(exp(-pow(1.0 + NL, 4.0)), 1.0, 0.01);
      c *= exp(-0.1 * pow2(1.0 - phase) * kRlh);
      c *= pow2(d);
      c *= pow4(visibility);
      color += 128.0 * iSun * phase * c * stepSize;
    }

    visibility *= exp(-128.0 * d * stepSize);
    t += stepSize;
  }

  return vec4(color, 1.0 - visibility);
}

#endif // CLOUDS_ENABLED

float phaseHG(vec3 rd, vec3 dSun, float g) {
  float u = dot(rd, dSun);
  float g2 = g * g;
  float c = (3.0 / (8.0 * PI)) * (1.0 - g2) / (2.0 + g2);
  return
    c * (1.0 + u * u) / pow(1.0 + g2 - 2.0 * g * u, 1.5);
}

// The air along the ray from `ro` toward `rd` (unit) as far as `tMax`, or to the sphere of radius `rClip`
// if it reaches that first (the ground, where the ray's end is not given): x, y, z the light it scatters
// toward `ro`, w its opacity (the mean of `trans`), and `trans` what it lets through of the light from
// behind, by colour. Lengths in the planet's radii (its centre the origin), the air's density measured from
// its sea level (radius 1).
// Seen from within the air the samples crowd toward the eye, where the air is densest; toward the star the
// light's own path is sampled as well, so a low star reddens.
vec4 atmosphereSpan(
  vec3 rd,
  vec3 ro,
  float tMax,
  vec3 dSun,
  float iSun,
  float rClip,
  float rAtmos,
  vec3 kRlh,
  vec3 kMie,
  float shRlh,
  float shMie,
  float g,
  out vec3 trans)
{
  trans = vec3(1.0);
  vec2 tAtmo = rsi(ro, rd, rAtmos);
  if (tAtmo.y < tAtmo.x)
    return vec4(0,0,0,0);
  vec2 tPlanet = rsi(ro, rd, rClip);
  tAtmo.x = max(0.0, tAtmo.x);
  if (tPlanet.x < tPlanet.y && tPlanet.x > 0.0)
    tAtmo.y = min(tAtmo.y, tPlanet.x);
  tAtmo.y = min(tAtmo.y, tMax);
  if (tAtmo.y <= tAtmo.x)
    return vec4(0,0,0,0);

  vec3 totalRlh = vec3(0.0);
  vec3 totalMie = vec3(0.0);
  float iOdRlh = 0.0;
  float iOdMie = 0.0;
  // Samples spaced by the square of their index within the air, evenly from outside it.
  float crowd = dot(ro, ro) < rAtmos * rAtmos ? 2.0 : 1.0;
  float span = tAtmo.y - tAtmo.x;
  // As many steps as the air changes along the ray: a short one (the ground a few kilometres off) crosses
  // air of about one density, a long one (the horizon, the sky) every height.
  int steps = clamp(int(ceil(float(iSteps) * span / (span + 3.0 * shMie))), 2, iSteps);
  for (int i = 0; i < iSteps; i++) {
    if (i >= steps) break;
    float t0 = span * pow(float(i) / float(steps), crowd);
    float t1 = span * pow(float(i + 1) / float(steps), crowd);
    float stepSize = t1 - t0;
    vec3 iPos = ro + rd * (tAtmo.x + 0.5 * (t0 + t1));
    float iHeight = length(iPos) - 1.0;

    float odStepRlh = exp(-iHeight / shRlh) * stepSize;
    float odStepMie = exp(-iHeight / shMie) * stepSize;
    iOdRlh += odStepRlh;
    iOdMie += odStepMie;

    // Toward the star: its light's optical depth to the air's edge, the steps crowding near the point.
    vec2 jAtmo = rsi(iPos, dSun, rAtmos);
    float jRlh = 0.0;
    float jMie = 0.0;
    for (int j = 0; j < jSteps; j++) {
      float u0 = float(j) / float(jSteps), u1 = float(j + 1) / float(jSteps);
      float jStepSize = jAtmo.y * (u1 * u1 - u0 * u0);
      vec3 jPos = iPos + dSun * (jAtmo.y * 0.5 * (u0 * u0 + u1 * u1));
      float jHeight = length(jPos) - 1.0;
      jRlh += exp(-jHeight / shRlh) * jStepSize;
      jMie += exp(-jHeight / shMie) * jStepSize;
    }

    vec3 attn = exp(-(kMie * (iOdMie + jMie) + kRlh * (iOdRlh + jRlh)));
    totalRlh += odStepRlh * attn;
    totalMie += odStepMie * attn;
  }

  float pRlh = phaseHG(rd, dSun, 0.0);
  float pMie = phaseHG(rd, dSun, g);
  trans = exp(-(kMie * iOdMie + kRlh * iOdRlh));
  return vec4(iSun * (pRlh * kRlh * totalRlh + pMie * kMie * totalMie), avg(1.0 - trans));
}

vec4 atmosphere(
  vec3 rd,
  vec3 ro,
  vec3 dSun,
  float iSun,
  float rPlanet,
  float rAtmos,
  vec3 kRlh,
  vec3 kMie,
  float shRlh,
  float shMie,
  float g)
{
  vec3 trans;
  vec4 result = atmosphereSpan(rd, ro, 1e30, dSun, iSun, rPlanet, rAtmos, kRlh, kMie, shRlh, shMie, g, trans);

#if CLOUDS_ENABLED
  /* Clouds. */ {
    vec4 clouds = integrateClouds(rd, ro, dSun, iSun, rPlanet, kRlh);
    result = mix(result, vec4(clouds.xyz, 1.0), clouds.w);
  }
#endif

  return result;
}

const vec3 kRayleigh = 2.0 * vec3(5.5, 13.0, 22.4);
const float kMie = 5;
const float hRayleigh = 0.1;
const float hMie = 0.03;
const float pMie = 0.758;

vec4 atmosphereDefault(vec3 rd, vec3 ro, float rPlanet, float rAtmo) {
  float atmoScale = (rAtmo - rPlanet) / rAtmo;
  return atmosphere(
    rd,
    (ro / rPlanet),
    starDir,
    22.0,
    1.0,
    rAtmo / rPlanet,
    kRayleigh,
    vec3(kMie),
    atmoScale * hRayleigh,
    atmoScale * hMie,
    pMie
  );
}

// A planet's own atmosphere (its look, `PlanetLook`): Rayleigh scattering by `sky` (Earth's
// 1, 1, 1), Mie by `haze` (dust and droplets: a paler limb, a glow round the sun, tinted toward
// `sky`'s warmth), both by `air` (its thickness, 0: none, and nothing drawn). Along the ray from `ro`
// (from the planet's centre) as far as `dist`, or to the sphere of `rClip` (both in the units of `rPlanet`);
// `trans` the light it lets through from behind, by colour.
// A planet's air (`atmospherePlanetSpan`'s): its Rayleigh and Mie scattering, and their scale heights
// (planet radii).
struct PlanetAir {
  vec3 kRlh;
  vec3 kMie;
  float shRlh;
  float shMie;
};

PlanetAir planetAir(float rPlanet, float rAtmo, vec3 sky, float haze, float air) {
  float atmoScale = (rAtmo - rPlanet) / rAtmo;
  vec3 dust = mix(vec3(1.0), sky / max(1e-3, max(sky.x, max(sky.y, sky.z))), 0.5);
  return PlanetAir(kRayleigh * sky * (0.45 * air), kMie * (0.05 + 0.6 * haze) * air * dust,
                   atmoScale * hRayleigh, atmoScale * hMie * (1.0 + 2.0 * haze));
}

// The star's light the planet's air scatters, as bright as the light its surfaces get: they are lit by 1.5
// times their albedo (planet_surface's kExposure), a Lambert surface's radiance being its albedo times the
// light over pi, so the air's is pi times that, and about a third more for the light scattered more than once,
// which the single scattering integrated here leaves out. From orbit a clear sea then lies dark under a thin
// blue veil, and land shows its own colours through it.
const float kPlanetAirSun = 3.14159265 * 1.5 * 1.3;

vec4 atmospherePlanetSpan(vec3 rd, vec3 ro, float dist, float rClip, float rPlanet, float rAtmo, vec3 sky,
                          float haze, float air, out vec3 trans) {
  trans = vec3(1.0);
  if (air <= 0.0) return vec4(0.0);
  PlanetAir k = planetAir(rPlanet, rAtmo, sky, haze, air);
  vec4 a = atmosphereSpan(
    rd,
    ro / rPlanet,
    dist / rPlanet,
    starDir,
    kPlanetAirSun,
    rClip / rPlanet,
    rAtmo / rPlanet,
    k.kRlh,
    k.kMie,
    k.shRlh,
    k.shMie,
    pMie,
    trans
  );
  // In the star's light: its black body's colour (Renderer:setStarLight, 1.5 for the Sun's brightness).
  a.xyz *= ubo_starLight.xyz / 1.5;
  return a;
}

// The share of the star's light, by colour, that reaches `p` (from the planet's centre, in the units of
// `rPlanet`) through the planet's air toward `L`: a low star's light reddened by the long path. Whether the
// planet itself is in the way is left to the caller (its terminator).
vec3 sunThroughAir(vec3 p, vec3 L, float rPlanet, float rAtmo, vec3 sky, float haze, float air) {
  if (air <= 0.0) return vec3(1.0);
  PlanetAir k = planetAir(rPlanet, rAtmo, sky, haze, air);
  vec3 q = p / rPlanet;
  float out1 = rsi(q, L, rAtmo / rPlanet).y;
  if (out1 <= 0.0) return vec3(1.0);
  float odR = 0.0, odM = 0.0;
  const int kSteps = 6;
  for (int j = 0; j < kSteps; j++) {
    float u0 = float(j) / float(kSteps), u1 = float(j + 1) / float(kSteps);
    float ds = out1 * (u1 * u1 - u0 * u0);
    float h = max(length(q + L * (out1 * 0.5 * (u0 * u0 + u1 * u1))) - 1.0, 0.0);
    odR += exp(-h / k.shRlh) * ds;
    odM += exp(-h / k.shMie) * ds;
  }
  return exp(-(k.kRlh * odR + k.kMie * odM));
}

// The share of the light the ground sends up, by colour, that the planet's air sends back down to it (its
// spherical albedo): a two-stream layer over the air's vertical optical depth, its haze counted by the share
// it turns aside rather than forward (1 - g). An Earth-like air sends back 3% of red, 7% of green, 12% of blue.
vec3 planetAirAlbedo(float rPlanet, float rAtmo, vec3 sky, float haze, float air) {
  if (air <= 0.0) return vec3(0.0);
  PlanetAir k = planetAir(rPlanet, rAtmo, sky, haze, air);
  vec3 tau = k.kRlh * k.shRlh + (1.0 - pMie) * k.kMie * k.shMie;
  return 0.75 * tau / (1.0 + 0.75 * tau);
}

// The air along the whole ray, to the planet's sea-level sphere or out of the air.
vec4 atmospherePlanet(vec3 rd, vec3 ro, float rPlanet, float rAtmo, vec3 sky, float haze, float air) {
  vec3 trans;
  return atmospherePlanetSpan(rd, ro, 1e30, rPlanet, rPlanet, rAtmo, sky, haze, air, trans);
}

#endif
