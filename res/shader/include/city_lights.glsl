// A colonised world's settlements, as their lights show on its night side (`Settlements`, uploaded by
// `PlanetMaterials.settlements`): each a record of four texels, one row, in `cityData`:
//   0: its centre (unit direction, the planet's own frame), its radius (radians: its built-up edge)
//   1: its density's decay length (radians), its brightness, its kind (0 a town, 1 a centre within a
//      greater one), how much of its light is white (LED) rather than sodium
//   2: its streets' heading, its culture (0 sprawl, 1 compact, 2 dense), its street field (-1 none)
//   3: unused
// and after them the highways between them (`Settlements.roads`), a row each:
//   0: one end (unit direction), its half-width (radians)
//   1: the other end, its brightness
//   2: how far out of each end's settlement it is built up along (radians), whether it crosses the sea
//   3: unused
// The light is people's: dense at the centre, thinning out as exp(-d / decay) (Clark's law) to a
// ragged edge, and no brighter in a metropolis than in a town; a metropolis is larger, and so
// brighter overall. The pixel's footprint widens each settlement's shape and dims it to match, so its
// total light stays the same at every distance: a town far off is a faint point, never a blob, and
// none flickers. Detail inside one (its districts) averages to its density, and fades in only once a
// pixel resolves it. The air round a settlement scatters a little of its light into a broad halo.
// Highways run between them, brightest where they leave a city (its arms), with villages strung
// along them.

// Sodium lamps, and warm LEDs (linear, before their brightness).
const vec3 kSodium = vec3(1.0, 0.56, 0.18);
const vec3 kWarmLed = vec3(1.0, 0.71, 0.42);

// Of a settlement's light, the share its air scatters into a halo about twice its radius across.
const float kCityHalo = 0.07;

// The light of the settlements at the unit direction `n` (the planet's frame), a pixel spanning `foot`
// radians: the first `count` records of `cityData`. Each record's own salt varies its outline. `halo`:
// the light their air scatters round them (seen over the sea as well).
vec3 cityLights(vec3 n, float foot, int count, out vec3 halo) {
  vec3 sum = vec3(0.0);
  halo = vec3(0.0);
  float w = 1.5 * foot;
  for (int i = 0; i < count; ++i) {
    vec4 a = texelFetch(cityData, ivec2(0, i), 0);
    float radius = a.w;
    float edge = sqrt(radius * radius + w * w);
    // The chord to its centre: the angle, for anything a settlement spans.
    float d = length(n - a.xyz);
    float glowRadius = sqrt(4.0 * radius * radius + w * w);
    if (d > max(edge + 2.0 * w + 0.3 * radius, 2.5 * glowRadius)) continue;
    vec4 b = texelFetch(cityData, ivec2(1, i), 0);
    vec3 tint = mix(kSodium, kWarmLed, b.w);
    // The halo: its share of the settlement's light (2π decay²), spread as a Gaussian over glowRadius.
    halo += kCityHalo * b.y * tint * (2.0 * b.x * b.x / (glowRadius * glowRadius))
        * exp(-d * d / (glowRadius * glowRadius));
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
    // Its districts lit with sodium or LED, as their streets were refitted (a patchwork from near).
    float refit = saturate(b.w + 0.7 * districts * gradNoise(n * (3.0 / b.x), salt + 5u));
    sum += b.y * density * mix(kSodium, kWarmLed, refit);
  }
  return sum;
}

// Of a highway's light, how much a village along it adds, and their spacing along it (radians, as a
// share of its length: about one every few of its arms' lengths), their radius against its width.
const float kVillageShare = 0.5;
const float kVillageRadius = 25.0;

// The light of the highways at the unit direction `n`, a pixel spanning `foot` radians: the `count`
// records of `cityData` from row `first`. Each winds gently about the great circle between its ends,
// its light across it a Gaussian widened to the pixel and dimmed to match (its light per length stays
// the same). Out of each city it is built up along both sides, a strip of suburb narrowing away from
// it (the city's arms); between, a faint line with villages along it, each a point of light where its
// draw falls.
vec3 roadLights(vec3 n, float foot, int first, int count) {
  vec3 sum = vec3(0.0);
  float w = 1.5 * foot;
  for (int k = 0; k < count; ++k) {
    int row = first + k;
    vec4 a = texelFetch(cityData, ivec2(0, row), 0);
    vec4 b = texelFetch(cityData, ivec2(1, row), 0);
    vec3 axis = cross(a.xyz, b.xyz);
    float span = length(axis);
    if (span < 1e-7) continue;
    axis /= span;
    float across = dot(n, axis);
    float width = sqrt(a.w * a.w + w * w);
    float reach = 4.0 * max(width, kVillageRadius * a.w);
    if (abs(across) > reach) continue;
    // Between its ends: on the near side of both their planes across it.
    float fromA = dot(n, cross(axis, a.xyz));
    float toB = dot(n, cross(b.xyz, axis));
    if (fromA < -reach || toB < -reach) continue;
    vec4 c = texelFetch(cityData, ivec2(2, row), 0);
    float length_ = asin(min(1.0, span));
    float along = clamp(fromA, 0.0, length_);
    // Its winding: away from the great circle by a few hundredths of its length, none at its ends.
    float t = along / length_;
    across -= 0.06 * length_ * sin(3.14159 * t) * gradNoise(vec3(t * 2.5, float(row) * 1.7, 3.0), 43u);
    float armA = exp(-along / max(c.x, 1e-6));
    float armB = exp(-(length_ - along) / max(c.y, 1e-6));
    float arms = 0.2 + armA + armB;
    float off2 = across * across + max(0.0, -fromA) * max(0.0, -fromA) + max(0.0, -toB) * max(0.0, -toB);
    float line = (a.w / width) * exp(-off2 / (width * width));
    // The suburb strip out of each city: a tenth of the city's radius (its arm is 2.5 radii) each side
    // where it leaves, narrowing as it goes.
    float strip = 0.04 * (c.x * armA + c.y * armB);
    float stripW = sqrt(strip * strip + w * w);
    float suburb = (armA + armB) * (strip * strip / (stripW * stripW)) * exp(-off2 / (stripW * stripW));
    // Villages: one in each stretch where its draw falls, at a point of its own.
    float spacing = max(0.06 * length_, 1.2 * (c.x + c.y));
    float cell = floor(along / spacing);
    float villages = 0.0;
    float vr = kVillageRadius * a.w;
    float vw = sqrt(vr * vr + w * w);
    for (int j = -1; j <= 1; ++j) {
      vec3 h = cellHash(vec3(cell + float(j), float(row), 7.0), 41u);
      if (h.x > 0.6) continue;
      float at = (cell + float(j) + 0.2 + 0.6 * h.y) * spacing;
      float dv2 = across * across + (along - at) * (along - at);
      villages += (0.5 + h.z) * (vr * vr / (vw * vw)) * exp(-dv2 / (vw * vw));
    }
    sum += (b.w * (line * arms + kVillageShare * villages) + 0.35 * suburb) * kSodium;
  }
  return sum;
}
