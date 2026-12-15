// A colonised world's settlements, as their lights show on its night side (`Settlements`, uploaded by
// `PlanetMaterials.settlements`): each a record of four texels, one row, in `cityData`:
//   0: its centre (unit direction, the planet's own frame), its radius (radians: its built-up edge)
//   1: its density's decay length (radians), its brightness, its kind (0 a town, 1 a centre within a
//      greater one), how much of its light is white (LED) rather than sodium
//   2: its streets' heading, its culture (0 sprawl, 1 compact, 2 dense), its street field (-1 none)
//   3: unused
// The light is people's: dense at the centre, thinning out as exp(-d / decay) (Clark's law) to a
// ragged edge, and no brighter in a metropolis than in a town; a metropolis is larger, and so
// brighter overall. The pixel's footprint widens each settlement's shape and dims it to match, so its
// total light stays the same at every distance: a town far off is a faint point, never a blob, and
// none flickers. Detail inside one (its districts) averages to its density, and fades in only once a
// pixel resolves it.

// Sodium lamps, and warm LEDs (linear, before their brightness).
const vec3 kSodium = vec3(1.0, 0.56, 0.18);
const vec3 kWarmLed = vec3(1.0, 0.71, 0.42);

// The light of the settlements at the unit direction `n` (the planet's frame), a pixel spanning `foot`
// radians: the first `count` records of `cityData`. Each record's own salt varies its outline.
vec3 cityLights(vec3 n, float foot, int count) {
  vec3 sum = vec3(0.0);
  float w = 1.5 * foot;
  for (int i = 0; i < count; ++i) {
    vec4 a = texelFetch(cityData, ivec2(0, i), 0);
    float radius = a.w;
    float edge = sqrt(radius * radius + w * w);
    // The chord to its centre: the angle, for anything a settlement spans.
    float d = length(n - a.xyz);
    if (d > edge + 2.0 * w + 0.3 * radius) continue;
    vec4 b = texelFetch(cityData, ivec2(1, i), 0);
    float decay = sqrt(b.x * b.x + w * w);
    uint salt = 911u + uint(i) * 17u;
    // Its outline ragged: the distance warped by a broad noise round it, as long as a pixel sees it.
    float rag = 1.0 - smoothstep(0.1 * radius, 0.5 * radius, w);
    float dw = d * (1.0 + rag * (0.2 * gradNoise(n * (2.0 / radius), salt)
        + 0.1 * gradNoise(n * (7.0 / radius), salt + 2u)));
    float density = (b.x * b.x) / (decay * decay) * exp(-dw / decay);
    // Its edge: the built-up area ends over about a sixth of its radius (and a pixel's width).
    density *= 1.0 - smoothstep(edge - 0.15 * radius - w, edge + w, dw);
    // Its districts and the blocks in them, brighter and darker, averaging out to its density (each
    // seen once a pixel spans less than a third of its size).
    float districts = 1.0 - smoothstep(0.1 * b.x, 0.35 * b.x, w);
    float blocks = 1.0 - smoothstep(0.03 * b.x, 0.1 * b.x, w);
    density *= 1.0 + 0.35 * districts * gradNoise(n * (5.0 / b.x), salt + 1u)
        + 0.35 * blocks * gradNoise(n * (16.0 / b.x), salt + 3u);
    sum += b.y * density * mix(kSodium, kWarmLed, b.w);
  }
  return sum;
}
