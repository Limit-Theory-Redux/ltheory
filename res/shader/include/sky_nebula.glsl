#ifndef include_sky_nebula
#define include_sky_nebula

/* -- The gas and dust of a system's sky ---------------------------------------------------
   Banks of gas and dust far round the eye (at the origin; a bank lies about 1 away), and the
   young stars that light them. gen/sky_light works out how much of each star's light reaches
   into the gas, gen/sky_nebula marches the sky through it.

   Turbulent gas has a density that varies by factors, not by sums: it is the exponential of
   noise, drawn out into threads along the ridges. A star blows and burns a hollow into the
   bank it stands in. Its wall is thicker, and what was dense stays behind in its shadow as
   fingers that point at the star: there the noise is drawn out along the way from it.

   The gas glows with its density squared, as far as a star's light keeps it ionized: all of
   it in the hollow, only the skin of a dense clump. So rims facing a star shine and the rest
   of the clump is a dark shape. Its hue follows how strongly it is ionized: `skyHot` near the
   star, `skyBody`, `skyEdge` where the light runs out. Dust takes light away (blue most),
   and scatters the stars' own.

   The includer declares, before including it: the banks and stars (below) and the noise
   volume `fogNoise` (gen/fog_noise).

     skyBank[i]    xyz its middle, w its radius (0: none)
     skyFlat[i]    xyz the way it is flattened along, w how much (0..1)
     skyStar[i]    xyz where a star stands, w the radius of its hollow (0: none)
     skyShine[i]   rgb its light, w how much of it ionizes
     skySeed       xyz where in the noise the sky lies, w how strongly its density varies
     skyLook       x how much dust, y how much the gas is drawn into threads, z how much it glows,
                   w how much the dust scatters

     skyClear      how far a star has cleared its hollow (0..1)

     skyNoise(q, foot)             the noise volume at q (in its cells), at a footprint's mip
     skyGas(p, foot, fine)         density at p; `fine` 0 leaves the finest forms out
     skyIonized(rho, flux)         how much of the gas is ionized there
     skyLight(p)                   how much of each star's light reaches p (0..1)
----------------------------------------------------------------------------- */

const int SKY_BANKS = 4;
const int SKY_STARS = 4;
// The half side of the box the banks lie in, for the light's volume.
const float SKY_BOX = 2.4;
// How far outside a bank (skyInside) its torn edge still reaches.
const float SKY_RIM = -1.0;

vec4 skyNoise(vec3 q, float foot) {
  return textureLod(fogNoise, q * 0.125, log2(max(foot * 16.0, 1.0)));
}

// Turned against each other, so the noise's own grid never lines up between its sizes.
vec3 skyTurnA(vec3 p) {
  return vec3(0.80 * p.y + 0.60 * p.z, -0.80 * p.x + 0.36 * p.y - 0.48 * p.z, -0.60 * p.x - 0.48 * p.y + 0.64 * p.z);
}

vec3 skyTurnB(vec3 p) {
  return vec3(0.36 * p.x + 0.48 * p.y - 0.80 * p.z, -0.80 * p.x + 0.60 * p.y, 0.48 * p.x + 0.64 * p.y + 0.60 * p.z);
}

// How far inside the banks p lies: 1 in a middle, 0 at an edge, below it outside. `bend` moves p, in a small
// bank by less.
float skyInside(vec3 p, vec3 bend) {
  float best = -4.0;
  for (int i = 0; i < SKY_BANKS; i++) {
    float r = skyBank[i].w;
    if (r <= 0.0) continue;
    vec3 q = (p - skyBank[i].xyz) / r + bend / max(r, 1.0);
    float along = dot(q, skyFlat[i].xyz);
    float squeeze = 1.0 / (1.0 - 0.75 * skyFlat[i].w);
    best = max(best, 1.0 - sqrt(max(dot(q, q) + along * along * (squeeze * squeeze - 1.0), 0.0)));
  }
  return best;
}

float skyGas(vec3 p, float foot, float fine) {
  float inside = skyInside(p, vec3(0.0));
  if (inside < SKY_RIM) return 0.0;

  vec4 big = skyNoise(p * 1.7 + skySeed.xyz, foot * 1.7);
  vec3 warp = big.rga - 0.5;
  // Bent and ragged: the large forms push the banks about, eat into them and reach out of them.
  float body = smoothstep(-0.3, 0.5, skyInside(p, 0.9 * warp) + 2.2 * (big.r - 0.5) + 0.7 * (big.b - 0.5));
  if (body <= 0.0) return 0.0;

  vec4 mid = skyNoise(skyTurnA(p) * 5.0 + skySeed.zxy + warp * 5.0, foot * 5.0);
  float shape = 1.5 * (big.a - 0.5) + mix(1.5 * (mid.r - 0.5), 1.9 * (mid.g - 0.42), skyLook.y);
  if (fine > 0.0) {
    vec4 small = skyNoise(skyTurnB(p) * 30.0 + skySeed.yzx + (mid.rga - 0.5) * 6.0, foot * 30.0);
    shape += fine * mix(0.8 * (small.r - 0.5), 1.1 * (small.g - 0.42), skyLook.y);
    // The finest, only where there is gas to show it
    if (shape > -0.4) {
      vec4 least = skyNoise(p * 170.0 + (small.rga - 0.5) * 5.0, foot * 170.0);
      shape += fine * mix(0.35 * (least.r - 0.5), 0.5 * (least.g - 0.42), skyLook.y);
    }
  }

  // The stars' hollows, their walls and the fingers left standing in them.
  float hollow = 1.0, wall = 0.0;
  for (int i = 0; i < SKY_STARS; i++) {
    float R = skyStar[i].w;
    if (R <= 0.0) continue;
    vec3 d = p - skyStar[i].xyz;
    float r = length(d);
    if (r > 2.2 * R) continue;
    vec3 way = d / max(r, 1e-4);
    vec4 finger = skyNoise(way * 2.6 + skySeed.xyz * (1.7 + float(i)) + way * (r / R) * 0.35, foot * 2.6 / R);
    float at = r / (R * (0.55 + 0.9 * finger.r + 0.35 * (mid.r - 0.5)));
    hollow *= mix(1.0, smoothstep(0.72, 1.0, at), skyClear);
    wall += skyClear * exp(-pow2((at - 1.08) / 0.14));
  }
  float rho = body * exp(skySeed.w * shape) * hollow * (1.0 + 1.6 * min(wall, 1.0));
  // Gas past a certain density cools and falls together: clouds with a sharp edge, in thin gas.
  return rho * (1.0 + 3.0 * smoothstep(2.6, 4.2, rho));
}

float skyIonized(float rho, float flux) {
  return flux / (flux + 0.12 * rho * rho + 0.5 * rho + 1e-4);
}

// The gas's extinction of light at density rho, by its dust.
float skyDust(float rho) {
  return 0.9 * skyLook.x * rho * rho / (rho + 2.0);
}

float skyReach(vec3 p, int i) {
  if (skyStar[i].w <= 0.0) return 0.0;
  const int STEPS = 40;
  vec3 way = skyStar[i].xyz - p;
  float far = length(way), tau = 0.0;
  float dt = far / float(STEPS);
  for (int k = 0; k < STEPS; k++) tau += skyGas(p + way * ((float(k) + 0.5) / float(STEPS)), dt, 0.0);
  // Light scattered on the way reaches deeper than the direct beam
  tau = skyDust(tau * dt);
  return mix(exp(-tau), exp(-0.25 * tau), 0.2);
}

vec4 skyLight(vec3 p) {
  return vec4(skyReach(p, 0), skyReach(p, 1), skyReach(p, 2), skyReach(p, 3));
}

#endif
