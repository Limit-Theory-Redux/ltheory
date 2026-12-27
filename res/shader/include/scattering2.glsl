#ifndef common_scattering2
#define common_scattering2

#define iSteps 12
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

// The air's columns (Rayleigh's and Mie's, their densities 1 at sea level) from the point at radius `r` out of the
// air, along a ray at the cosine `mu` to the vertical there; `density` the air's at the point. In closed form, for
// air thinning exponentially over the scale heights `sh` (lengths in the planet's radii): the Chapman function,
// sqrt(pi x / 2) erfcx(mu sqrt(x / 2)) for x = r / sh, with Ren and MacKenzie's (2007) erfcx, within 1% of the
// integral at every angle. A ray that starts downward is the whole chord through its lowest point less the way
// behind it; one that enters the planet meets air too dense to let light through.
vec2 airColumn(float r, float mu, vec2 sh, vec2 density) {
  vec2 c = sqrt(0.5 * PI * r / sh);
  vec2 cm = c * abs(mu);
  vec2 up = sh * density * c * 2.911 / (1.911 * cm + sqrt(cm * cm + 8.474));
  if (mu >= 0.0) return up;
  float low = r * sqrt(max(1.0 - mu * mu, 0.0));
  vec2 chord = 2.0 * sh * exp(min((1.0 - low) / sh, vec2(60.0))) * sqrt(0.5 * PI * low / sh);
  return max(chord - up, vec2(0.0));
}

// The share of the dust's `g` that light keeps once it has met dust before.
const float kSpreadGlow = 0.2;
// Light the air has scattered before lights it again: this share of the star's, from all round and through a quarter
// of the depth its beam meets (as Wrenninge et al. 2013's octaves have it in clouds). Straight up through an Earth's
// air it adds about a third to the light scattered once; along a thick air's horizon, where hardly any comes straight,
// it is nearly all there is.
const float kAgain = 0.3;

// The air along the ray from `ro` toward `rd` (unit) as far as `tMax`, or to the sphere of radius `rClip`
// if it reaches that first (the ground, where the ray's end is not given): x, y, z the light it scatters
// toward `ro`, w its opacity (the mean of `trans`), and `trans` what it lets through of the light from
// behind, by colour. Lengths in the planet's radii (its centre the origin), the air's density measured from
// its sea level (radius 1). Of the light the dust meets it scatters the share `dust` on, by colour, and takes in the
// rest.
// Light that has crossed much dust has turned in it more than once: it is scattered on more evenly
// (`kSpreadGlow`), so a dusty horizon under the star is a wide pale glow.
// The samples crowd toward the ray's lowest point, where the air is densest: the eye's end looking up, the
// ground's looking down from high up, the middle along the limb. The star's light reaches each through the
// air's column toward it (`airColumn`), so a low star reddens.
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
  vec3 dust,
  float shRlh,
  float shMie,
  float g,
  int most,  // no more steps than this along it, up to `iSteps`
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

  vec2 sh = vec2(shRlh, shMie);
  vec3 totalRlh = vec3(0.0);
  vec3 totalMie = vec3(0.0);
  vec3 straightMie = vec3(0.0);  // the part of it whose light met no other dust on its way
  vec3 againRlh = vec3(0.0), againMie = vec3(0.0);  // what light scattered before adds
  vec2 passed = vec2(0.0);
  // The samples even in the square root of their distance from the lowest point, either way.
  float lowest = clamp(-dot(ro, rd), tAtmo.x, tAtmo.y);
  float before = sqrt(lowest - tAtmo.x);
  float along = before + sqrt(tAtmo.y - lowest);
  // As many steps as the air changes along the ray: a short one (the ground a few kilometres off) crosses
  // air of about one density, a long one (the horizon, the sky) every height.
  float span = tAtmo.y - tAtmo.x;
  int steps = clamp(int(ceil(float(most) * span / (span + 6.0 * shMie))), 3, most);
  float t0 = tAtmo.x;
  for (int i = 0; i < iSteps; i++) {
    if (i >= steps) break;
    float w = float(i + 1) / float(steps) * along - before;
    float t1 = lowest + w * abs(w);
    vec3 at = ro + rd * (0.5 * (t0 + t1));
    float r = length(at);
    vec2 density = exp((1.0 - r) / sh);
    vec2 here = density * (t1 - t0);
    // The light's way: from the star to here, and from here to the ray's start.
    vec2 way = airColumn(r, dot(at, dSun) / r, sh, density) + passed + 0.5 * here;
    vec3 attn = exp(-(kRlh * way.x + kMie * way.y));
    totalRlh += here.x * attn;
    totalMie += here.y * attn;
    straightMie += here.y * attn * exp(-kMie * way.y);
    vec3 again = kAgain * sqrt(sqrt(attn));
    againRlh += here.x * again;
    againMie += here.y * again;
    passed += here;
    t0 = t1;
  }

  float pRlh = phaseHG(rd, dSun, 0.0);
  float pMie = phaseHG(rd, dSun, g);
  float pSpread = phaseHG(rd, dSun, kSpreadGlow * g);
  trans = exp(-(kRlh * passed.x + kMie * passed.y));
  vec3 mie = pMie * straightMie + pSpread * (totalMie - straightMie + againMie);
  return vec4(iSun * (kRlh * (pRlh * totalRlh + againRlh / (4.0 * PI)) + kMie * dust * mie), avg(1.0 - trans));
}

vec4 atmosphereSpan(vec3 rd, vec3 ro, float tMax, vec3 dSun, float iSun, float rClip, float rAtmos, vec3 kRlh,
                    vec3 kMie, vec3 dust, float shRlh, float shMie, float g, out vec3 trans) {
  return atmosphereSpan(rd, ro, tMax, dSun, iSun, rClip, rAtmos, kRlh, kMie, dust, shRlh, shMie, g, iSteps, trans);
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
  vec4 result = atmosphereSpan(rd, ro, 1e30, dSun, iSun, rPlanet, rAtmos, kRlh, kMie, vec3(1.0), shRlh, shMie, g,
                               trans);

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
  vec3 dust;     // the share of the light its dust meets that it scatters on (the rest it takes in)
  float shRlh;
  float shMie;
  float g;       // how far its dust turns the light on (`phaseHG`): thin haze's glow close round the star
};

// The air's top, in Rayleigh scale heights over the sea (`PlanetLook.setAir` sets `atmoScale` by it).
const float kAirHeights = 12.0;

// How many times its height an air is drawn at from space, where at its real one it would be a line a pixel or two
// wide; and between which heights of the eye over the ground (planet radii) it grows to that. Its depth straight up
// stays, so a world's disc does.
const float kAirSwell = 4.0;
const vec2 kAirSwells = vec2(0.02, 0.45);
// The highest an air's top may reach (radii), within its shell's mesh (`PlanetLook`'s `AIR_TOP`).
const float kAirTop = 1.45;

// The air's top (planet radii) as an eye `eyeR` radii from the planet's centre sees it, `top` its real one.
float airTopSeen(float top, float eyeR) {
  return min(1.0 + (top - 1.0) * mix(1.0, kAirSwell, smoothstep(kAirSwells.x, kAirSwells.y, eyeR - 1.0)), kAirTop);
}
// An Earth's air's vertical optical depth to Rayleigh scattering over `kRayleigh`.
const float kAirColumn = 0.00409;

// By how thick the air is (`air`, an Earth's 1) and how much dust and how many droplets it carries (`haze`), as
// optical depths straight up: an Earth's clear sky 0.05 in red to 0.2 in blue, its haze from clean air's 0.004 by
// the square of `haze` to a dusty desert's 0.1 to 0.3 (measured over the Sahara: 0.1 to 0.4). Dust is of its sky's
// colour by what it takes in, so thick haze keeps it, where one that only scattered would turn white. Dust lies low, a
// couple of kilometres deep under an Earth's air, and is mixed higher the more there is. Thick haze scatters each
// ray more than once, so its glow round the star is wider and paler than thin haze's; in the thickest (a Venus's)
// what comes through has turned so often that hardly any glow is left.
PlanetAir planetAir(float rPlanet, float rAtmo, vec3 sky, float haze, float air) {
  float sh = (rAtmo / rPlanet - 1.0) / kAirHeights;
  float shDust = sh * min(0.15 + 0.6 * haze, 1.0);
  vec3 dust = sky / max(1e-3, max(sky.x, max(sky.y, sky.z)));
  float depth = (0.004 + 0.35 * haze * haze) * min(3.0 * air, 1.0);
  return PlanetAir(kRayleigh * sky * (kAirColumn * air / sh), vec3(depth / shDust), dust, sh, shDust,
                   mix(0.7, 0.55, smoothstep(0.02, 0.2, depth)) - 0.25 * smoothstep(0.12, 0.3, depth));
}

// The star's light the planet's air scatters, as bright as the light its surfaces get: they are lit by 1.5
// times their albedo (planet_surface's kExposure), a Lambert surface's radiance being its albedo times the
// light over pi, so the air's is pi times that. From orbit a clear sea then lies dark under a thin
// blue veil, and land shows its own colours through it.
const float kPlanetAirSun = 3.14159265 * 1.5;

// (In `most` steps at the most.)
vec4 atmospherePlanetSpan(vec3 rd, vec3 ro, float dist, float rClip, float rPlanet, float rAtmo, vec3 sky,
                          float haze, float air, int most, out vec3 trans) {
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
    k.dust,
    k.shRlh,
    k.shMie,
    k.g,
    most,
    trans
  );
  // In the star's light: its black body's colour (Renderer:setStarLight, 1.5 for the Sun's brightness).
  a.xyz *= ubo_starLight.xyz / 1.5;
  return a;
}

vec4 atmospherePlanetSpan(vec3 rd, vec3 ro, float dist, float rClip, float rPlanet, float rAtmo, vec3 sky,
                          float haze, float air, out vec3 trans) {
  return atmospherePlanetSpan(rd, ro, dist, rClip, rPlanet, rAtmo, sky, haze, air, iSteps, trans);
}

// The share of the star's light, by colour, that reaches `p` (from the planet's centre, in the units of
// `rPlanet`) through the planet's air toward `L`: a low star's light reddened by the long path. Whether the
// planet itself is in the way is left to the caller (its terminator).
vec3 sunThroughAir(vec3 p, vec3 L, float rPlanet, float rAtmo, vec3 sky, float haze, float air) {
  if (air <= 0.0) return vec3(1.0);
  PlanetAir k = planetAir(rPlanet, rAtmo, sky, haze, air);
  vec3 q = p / rPlanet;
  float r = length(q);
  vec2 sh = vec2(k.shRlh, k.shMie);
  vec2 column = airColumn(r, dot(q, L) / r, sh, exp((1.0 - r) / sh));
  return exp(-(k.kRlh * column.x + k.kMie * column.y));
}

// The share of the light the ground sends up, by colour, that the planet's air sends back down to it (its
// spherical albedo): a two-stream layer over the air's vertical optical depth, its haze counted by the share
// it turns aside rather than forward (1 - g). An Earth-like air sends back 3% of red, 7% of green, 12% of blue.
vec3 planetAirAlbedo(float rPlanet, float rAtmo, vec3 sky, float haze, float air) {
  if (air <= 0.0) return vec3(0.0);
  PlanetAir k = planetAir(rPlanet, rAtmo, sky, haze, air);
  vec3 tau = k.kRlh * k.shRlh + (1.0 - k.g) * k.kMie * k.dust * k.shMie;
  return 0.75 * tau / (1.0 + 0.75 * tau);
}

// The air along the whole ray, to the planet's sea-level sphere or out of the air.
vec4 atmospherePlanet(vec3 rd, vec3 ro, float rPlanet, float rAtmo, vec3 sky, float haze, float air) {
  vec3 trans;
  return atmospherePlanetSpan(rd, ro, 1e30, rPlanet, rPlanet, rAtmo, sky, haze, air, trans);
}

#endif
