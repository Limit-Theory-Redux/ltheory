#include fragment
#include deferred
#include math
#include noise
#include planet_detail
#include space_fog
#include star_surface
#include draw_block

// A star's surface, by its look (`StarLook`, `PlanetMaterials.star`), worked out as temperatures that its
// light follows from (include/star_surface): convection granules with their dark lanes, spot groups in its
// active latitudes and the bright grains round them, its disc cooler toward the edge, a fast star's equator
// cooler than its poles; a swollen star's few huge cells, its edge without a line; a brown dwarf's clouds
// with hotter gas in their gaps; a neutron star's glassy crust, hot where its field leaves it.
// Drawn at its HDR brightness: bloom and the lens flare carry it, so a small disc burns white and blooms; as
// it fills the view the exposure adapts to it (`RenderCoreSystem:adaptToStar`), down to where its colour and
// detail show under the glare. The space haze's glow lies over it as over everything, but the haze does not
// hide it (`hazeSeen`): it is the light the haze glows with.
// What is finer than a pixel fades out, with integer hashes (no tiling, no precision patterns).

// Per-draw values of the group-2 draw block (see MaterialDefs.lua).
#define time (drawUser[0].x)

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;       // its black body's colour (linear, brightest channel 1)
  float glow;       // its surface brightness, by its temperature (the Sun's 1)
  float kelvin;     // its temperature
  float cells;      // convection cells a radian
  float contrast;   // how far they lie off its temperature (a share), 0 none
  float limb;       // 0..1 how far the disc darkens toward the edge
  float spots;      // its spot groups
  float spotSize;   // the largest's radius (radians)
  float spotCool;   // how much cooler an umbra is (a share)
  float activity;   // 0..1 the bright grains round its spots
  float style;      // 0 photosphere, 1 a brown dwarf's clouds, 3 a neutron star's crust
  float bands;      // its clouds' bands, from pole to pole
  float seed;       // 0..1
  float flares;     // 0..1 how often and how bright it bursts (a magnetar's, a protostar's)
  float oblate;     // how much shorter its poles are than its equator (a share)
  float envelope;   // 0..1 how swollen it is: its edge without a line
  float spin;       // a neutron star's turns a second
  float tilt;       // 0..1 how far its field leans from its axis
};

// The light the star's pixels are drawn at, its middle's brightest channel, before the exposure adapts:
// past the tone curve's white, so it burns white and blooms.
const float kStar = 2.6;

// It is shown as a telescope's filter shows it, or its surface would be a plain white disc: its light's
// differences over it raised to this power, its colour to that: less on a hot star, whose blue is deep already, least on the hottest, so bright that
// a deep blue would clip to cyan.
const float kDeep = 1.9, kTint = 2.0, kTintHot = 1.1, kTintHottest = 0.6;

// How many of its network's cells lie along a radian.
const float NETWORK = 19.0;

// The share of a pixel at `depth` the space haze leaves seen (`light/composite`): a star always lies where
// the haze is at its thickest, or past half the far plane, where it only softens the backdrop.
float hazeSeen(float depth) {
  if (depth >= 0.5 * farPlane) return 1.0 - spaceSkyHaze;
  return max(exp(-spaceFogDensity * depth), 1.0 - spaceFogMax);
}

void main() {
  vec3 N = normalize(normal);
  vec3 V = normalize(eye - pos);
  vec3 P = normalize(vertPos);
  float mu = max(0.0, dot(N, V));
  float foot = length(fwidth(P));  // a pixel's footprint over its surface (radians)
  uint salt = uint(seed * 65535.0);
  // It turns as a whole.
  float turn = time * 0.004;
  vec3 Q = vec3(cos(turn) * P.x - sin(turn) * P.z, P.y, sin(turn) * P.x + cos(turn) * P.z);

  float T = 1.0;    // its temperature here, over its own
  float gain = 1.0;
  if (style < 0.5) {
    // Gravity is weaker over a flattened star's bulge: cooler gas (von Zeipel's law)
    T *= 1.0 - 0.9 * oblate * (1.0 - pow(P.y * P.y, 0.8));
    vec2 s = spots > 0.0 ? spotGroups(Q, spots, spotSize, salt + 80u, foot) : vec2(0.0);
    if (contrast > 0.0 && cells > 8.0) {
      // In a spot its field holds the gas still: no granules there
      float amp = contrast * (1.0 - smoothstep(0.15, 0.5, s.x));
      if (amp > 0.0) T *= 1.0 + 2.2 * amp * granuleHeat(Q, cells, time * 0.05, salt, foot);
      T *= 1.0 + 0.25 * contrast * surfaceFbm(Q * cells * 0.13, 3, salt + 70u);
      // The network: field swept to the rims of flows some thirty granules wide, which glow, more so and
      // closed into bright plage round its spot groups
      float web = networkAt(Q, NETWORK, salt + 71u, foot);
      T *= 1.0 + contrast * (0.45 * (web - 0.3) + (0.4 + activity) * s.y * s.y * (0.35 + 1.5 * web)) * (1.0 - s.x);
    } else if (contrast > 0.0) {
      // A few huge cells of unequal size, soft, with a finer unevenness in them
      vec3 q = Q * cells + 0.5 * vec3(surfaceFbm(Q * 2.1, 3, salt + 1u), surfaceFbm(Q * 2.1 + 7.0, 3, salt + 1u),
        surfaceFbm(Q * 2.1 + 3.0, 3, salt + 1u));
      vec2 k = cellsAt(q, time * 0.02, salt);
      T *= 1.0 + contrast * (smoothstep(0.0, 0.7, k.y - k.x) - 0.55
        + 0.9 * surfaceFbm(Q * cells * 1.3 + 4.0, 6, salt + 5u) + 0.5 * surfaceFbm(Q * 1.3, 2, salt + 6u));
    }
    if (spots > 0.0) {
      T *= 1.0 - spotCool * s.x;
      // Faculae: bright grains of the network round the groups, seen at a slant
      float net = 1.0 - smoothstep(0.0, 0.22, abs(surfaceFbm(Q * 38.0, 3, salt + 90u)));
      T *= 1.0 + 0.055 * (0.4 + activity) * s.y * net * net * detailFade(foot, 38.0) * pow(1.0 - mu, 1.2) * (1.0 - s.x);
    }
  } else if (style < 1.5) {
    T *= mix(1.09, 0.89, dwarfClouds(Q, bands, time, salt));
  } else {
    // A crust smooth as glass, brightest where its field's lines leave it, cracked by quakes
    float phi = time * spin * 6.2832 + seed * 20.0, lean = tilt * 1.2;
    vec3 pole = vec3(sin(lean) * cos(phi), cos(lean), sin(lean) * sin(phi));
    float off = abs(dot(P, pole));
    float cap = smoothstep(0.80, 0.97, off + 0.06 * surfaceFbm(P * 7.0, 4, salt + 5u));
    vec3 c = P * 2.6 + 0.12 * surfaceWarp(P * 6.0, salt + 2u);
    float crack = 1.0 / (1.0 + sq(70.0 * gradNoise(c, salt + 3u)))
      + 0.6 / (1.0 + sq(60.0 * gradNoise(c * 2.1 + 4.0, salt + 4u)));
    float quake = crack * smoothstep(0.75, 0.95, sin(time * 1.7 + 6.0 * P.x)) * detailFade(foot, 30.0);
    gain = 0.45 + 0.25 * surfaceFbm(P * 4.0, 5, salt + 7u) + 1.6 * cap * cap + 0.8 * flares * quake;
  }
  T *= limbTemp(mu, limb);

  vec3 light = lightAt(kelvin * T, kelvin, color) * gain;
  if (style < 0.5) {
    float tint = mix(kTint, kTintHot, smoothstep(7000.0, 12000.0, kelvin));
    tint = mix(tint, kTintHottest, smoothstep(20000.0, 36000.0, kelvin));
    light = pow(color, vec3(tint)) * pow(light / max(color, vec3(1e-3)), vec3(kDeep));
  }
  if (style > 0.5 && style < 1.5) {
    // Sodium and potassium in its air take the yellow and green out of its light, more the cooler it is: from a
    // dull orange-red to a magenta brown, never a pure red
    float cool = 1.0 - smoothstep(1100.0, 2100.0, kelvin);
    light *= vec3(1.0, mix(0.52, 0.7, cool), 1.0);
    light.b += mix(0.01, 0.035, cool) * light.r;
    light = mix(vec3(dot(light, vec3(0.2126, 0.7152, 0.0722))), light, mix(0.85, 0.62, cool));
  }
  if (envelope > 0.0) {
    // Its edge gives way to its thin outer layers (which `starcorona` draws on past it)
    float off = sqrt(max(1.0 - mu * mu, 0.0));   // the ray's closest approach, radii
    vec3 closest = P - dot(P, V) * V;
    float depth = envelopeDepth(normalize(closest + 1e-5), envelope, salt);
    vec3 outer = lightAt(kelvin * 0.84, kelvin, color) * 0.55;
    light = mix(outer, light, 1.0 - exp((off - 1.0) / depth * 2.6));
    light *= envelopeDust(closest, envelope, salt);
  }

  // Flares: now and then a burst.
  if (flares > 0.0) {
    float burst = max(0.0, sin(time * 0.23 + seed * 40.0) * sin(time * 0.61 + seed * 13.0));
    light *= 1.0 + 0.6 * flares * pow(burst, 6.0);
  }

  setAlbedo(light * glow * kStar / max(hazeSeen(length(pos - eye)), 0.03));
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(0);
  setMaterial(Material_NoShade);
}
