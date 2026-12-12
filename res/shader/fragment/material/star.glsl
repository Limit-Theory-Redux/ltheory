#include fragment
#include deferred
#include math
#include noise
#include draw_block

// A star's photosphere, by its look (`StarLook`, `PlanetMaterials.star`): its black body's colour,
// convection granules and their dark lanes, sunspots in its active latitudes, bright faculae toward
// the limb, and its disc darkening and reddening toward the edge; or, for a brown dwarf, glowing cloud
// bands.

// Per-draw values of the group-2 draw block (see MaterialDefs.lua).
#define time (drawUser[0].x)

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;       // its black body's colour (linear, brightest channel 1)
  float glow;       // its surface brightness, by its temperature (the Sun's 1)
  float granules;   // 0 fine convection cells .. 1 a few huge ones (a giant's)
  float spots;      // 0..1 how many dark spots
  float activity;   // 0..1 faculae
  float limb;       // 0..1 how far the disc darkens toward the edge
  float style;      // 0 photosphere, 1 bands (a brown dwarf)
  float bands;      // its bands, from pole to pole
  float seed;       // 0..1
  float flares;     // 0..1 how often and how bright it bursts (a magnetar's, a protostar's)
};

// The light the star's pixels are drawn at: its brightest channel just over 1, bright enough to
// glow but short of the tone curve's white, where its colour would be lost.
const float kStar = 1.5;

float fbm(vec3 p, int octaves) {
  float a = 0.0, w = 0.5, tw = 0.0;
  for (int i = 0; i < octaves; ++i) {
    a += w * smoothNoise(p);
    tw += w;
    p = p * 2.03 + vec3(17.1, 5.3, 11.7);
    w *= 0.5;
  }
  return a / tw;
}

// Convection cells: the distance to the nearest cell's centre and the second nearest, each centre
// wandering slowly (granules rise, spread and sink over minutes).
vec2 cells(vec3 p, float t) {
  vec3 f = floor(p);
  float d1 = 1e9, d2 = 1e9;
  for (int x = -1; x <= 1; ++x)
  for (int y = -1; y <= 1; ++y)
  for (int z = -1; z <= 1; ++z) {
    vec3 c = f + vec3(float(x), float(y), float(z));
    vec3 h = noise3(noise(vec4(c, seed * 37.1)) * 97.3);
    vec3 o = 0.5 + 0.35 * sin(t * (0.6 + h) + 6.2832 * h);
    float d = length(p - (c + o));
    if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
  }
  return vec2(d1, d2);
}

void main() {
  vec3 N = normalize(normal);
  vec3 V = normalize(eye - pos);
  vec3 P = normalize(vertPos);
  float mu = max(0.0, dot(N, V));
  float lat = asin(clamp(P.y, -1.0, 1.0));
  vec3 so = vec3(seed * 71.3, seed * 13.7, seed * 29.1);
  float t = time;

  float intensity;
  if (style > 0.5) {
    // A brown dwarf: cloud bands glowing from below, darker where the cloud is thick.
    float y = lat / (0.5 * PI);
    float turb = fbm(P * vec3(2.0, 6.0, 2.0) + so + vec3(t * 0.002, 0.0, 0.0), 4) - 0.5;
    float band = 0.5 + 0.5 * sin((y + 0.08 * turb) * max(1.0, bands) * 0.5 * PI + so.x);
    intensity = 0.55 + 0.45 * band + 0.25 * turb;
  } else {
    // Differential rotation: the equator turns faster than the poles.
    float spin = t * 0.004 * (1.0 - 0.3 * P.y * P.y);
    vec3 Q = vec3(cos(spin) * P.x - sin(spin) * P.z, P.y, sin(spin) * P.x + cos(spin) * P.z);

    // Granules: bright cell centres, darker lanes between (finer on a dwarf, few and huge on a giant),
    // their grid warped so no two cells match; the lanes wider and softer on the large cells.
    float freq = mix(70.0, 7.0, granules);
    vec3 G = Q * freq + so;
    G += mix(0.6, 1.4, granules) * (vec3(fbm(Q * freq * 0.3 + so, 2), fbm(Q * freq * 0.3 + so + 9.1, 2),
                     fbm(Q * freq * 0.3 + so + 4.7, 2)) - 0.5);
    vec2 c = cells(G, t * 0.05);
    // Small cells: bright with sharp dark lanes; huge ones (a giant's): brightest at their centres,
    // dimming softly outward, no straight edges.
    float lanes = smoothstep(0.0, 0.45, c.y - c.x);
    float blobs = 1.0 - smoothstep(0.1, 0.95, c.x);
    float granule = mix(lanes, blobs, smoothstep(0.5, 0.9, granules));
    // Faded out where a cell covers less than a pixel or two: there they would only flicker.
    float footprint = length(fwidth(G));
    float seen = 1.0 - smoothstep(0.25, 0.8, footprint);
    // Supergranulation: a broad pattern over the granules.
    float superg = fbm(Q * freq * 0.18 + so + 40.0, 3);
    float contrast = mix(0.3, 0.2, granules) * seen;
    intensity = 1.0 - contrast + contrast * granule + 0.15 * (superg - 0.5);
    if (granules <= 0.0) intensity = 1.0;

    // Sunspots: in bands at mid latitudes either side of the equator, a dark umbra in a penumbra.
    if (spots > 0.0) {
      float alat = abs(lat);
      float zone = smoothstep(0.06, 0.16, alat) * (1.0 - smoothstep(0.45, 0.65, alat));
      float field = fbm(Q * 5.0 + so + 90.0, 4) * zone;
      float edge = 0.72 - 0.16 * spots;
      float penumbra = smoothstep(edge - 0.05, edge, field);
      float umbra = smoothstep(edge + 0.03, edge + 0.06, field);
      intensity *= 1.0 - 0.4 * penumbra - 0.45 * umbra;
    }

    // Faculae: bright patches toward the limb, where the active regions are.
    float fac = smoothstep(0.55, 0.75, fbm(Q * 9.0 + so + 150.0, 3)) * pow(1.0 - mu, 2.0);
    intensity += 0.35 * activity * fac;
  }

  // Limb darkening (a quadratic law): the disc dims toward the edge, more on a cool star.
  float m1 = 1.0 - mu;
  intensity *= max(0.05, 1.0 - limb * (0.8 * m1 + 0.2 * m1 * m1));
  // And reddens there: its light from higher, cooler layers.
  vec3 tint = pow(vec3(max(mu, 0.02)), vec3(0.0, 0.08, 0.2) * limb);

  // Flares: now and then a burst (as its corona's, `starcorona.glsl`).
  if (flares > 0.0) {
    float burst = max(0.0, sin(t * 0.23 + seed * 40.0) * sin(t * 0.61 + seed * 13.0));
    intensity *= 1.0 + 0.6 * flares * pow(burst, 6.0);
  }

  vec3 finalColor = color * tint * intensity * glow * kStar;

  setAlbedo(finalColor);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(0);
  setMaterial(Material_NoShade);
}
