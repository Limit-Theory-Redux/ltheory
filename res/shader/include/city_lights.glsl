// A colonised world's settlements, as their lights show on its night side (`Settlements`, uploaded by
// `PlanetMaterials.settlements`): each a record of five texels, one row, in `cityData`:
//   0: its centre (unit direction, the planet's own frame), its radius (radians: its built-up edge)
//   1: its density's decay length (radians), its brightness as a point from afar, its kind (0 a town, 1
//      a centre within a greater one), how much of its light is white (LED) rather than sodium
//   2: its streets' heading, its culture (0 sprawl, 1 compact, 2 dense), whether it has a light map,
//      the map's half-width (radians)
//   3: the map's place in `cityLights` (its corner and side, in the atlas's uv), its coarsest mip
//   4: its texels' size (radians), the radiance of a unit of the map, 0, 0
// and after them the highways between them (`Settlements.roads`), a row each:
//   0: one end (unit direction), its half-width (radians)
//   1: the other end, its brightness
//   2: how far out of each end's settlement it is built up along (radians), whether it crosses the sea, its number
//   3, 4: unused
// and after those a cap round every `kCityGroup` settlements, then round every as many highways, a row each, so a
// place far from them reads none of them:
//   0: its middle (unit direction), how far from it (a chord) any of their light reaches
// Up close a settlement is its light map (`CityLights`): the lamps along its streets as grown on a
// worker, sodium on its avenues and whiter on its local streets, brightest downtown, dark where no road
// goes; its mips average it for the pixel, so it neither shimmers nor blurs. From afar, and until its
// map has come, it is a point of the same light: dense at its centre and thinning out as exp(-d / decay)
// (Clark's law) to a ragged edge, widened to the pixel and dimmed to match, so its total light is the
// same at every distance. The air round it scatters a little of its light into a faint halo.
// Highways run between them: thin lines, lit where they leave a city, with villages strung along them.

// A basis on the tangent plane at the unit direction `c`, turned by `heading`: its streets' axes (as
// `CityLights.axes`).
mat2x3 streetAxes(vec3 c, float heading) {
  vec3 up = abs(c.y) > 0.9 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
  vec3 e = normalize(cross(up, c));
  vec3 f = cross(c, e);
  float ch = cos(heading), sh = sin(heading);
  return mat2x3(e * ch + f * sh, f * ch - e * sh);
}

// Sodium lamps, and warm LEDs (linear, before their brightness).
const vec3 kSodium = vec3(1.0, 0.56, 0.18);
const vec3 kWarmLed = vec3(1.0, 0.71, 0.42);

const int kCityGroup = 8;

// Whether the direction `n` lies outside the cap in row `row`, its light widened by `w` for the pixel.
bool outsideCap(vec3 n, float w, int row) {
  vec4 cap = texelFetch(cityData, ivec2(0, row), 0);
  return length(n - cap.xyz) > cap.w + 6.0 * w;
}

// Of a settlement's light, the share its air scatters into a halo about twice its radius across.
const float kCityHalo = 0.025;

// The light of the settlements at the unit direction `n` (the planet's frame), a pixel spanning `foot`
// radians: the first `count` records of `cityData`, their caps from row `caps`. `halo`: the light their
// air scatters round them (seen over the sea as well).
vec3 cityLights(vec3 n, float foot, int count, int caps, out vec3 halo) {
  vec3 sum = vec3(0.0);
  halo = vec3(0.0);
  float w = 1.5 * foot;
  for (int i = 0; i < count; ++i) {
    if (i % kCityGroup == 0 && outsideCap(n, w, caps + i / kCityGroup)) {
      i += kCityGroup - 1;
      continue;
    }
    vec4 a = texelFetch(cityData, ivec2(0, i), 0);
    vec4 s = texelFetch(cityData, ivec2(2, i), 0);
    float radius = a.w;
    float edge = sqrt(radius * radius + w * w);
    // The chord to its centre: the angle, for anything a settlement spans.
    float d = length(n - a.xyz);
    float glowRadius = sqrt(4.0 * radius * radius + w * w);
    if (d > max(max(edge + 2.0 * w + 0.3 * radius, 2.5 * glowRadius), 1.42 * s.w)) continue;
    vec4 b = texelFetch(cityData, ivec2(1, i), 0);
    vec3 tint = mix(kSodium, kWarmLed, b.w);
    // The halo: its share of the settlement's light (2π decay²), spread as a Gaussian over glowRadius.
    halo += kCityHalo * b.y * tint * (2.0 * b.x * b.x / (glowRadius * glowRadius))
        * exp(-d * d / (glowRadius * glowRadius));
    // Its map, once a pixel is under a tenth of its half-width.
    float mapSeen = s.z > 0.5 ? 1.0 - smoothstep(0.08 * s.w, 0.2 * s.w, foot) : 0.0;
    if (mapSeen < 1.0) {
      // As a point: its light widened to the pixel, its outline ragged as long as a pixel sees it.
      float decay = sqrt(b.x * b.x + w * w);
      uint salt = 911u + uint(i) * 17u;
      float rag = 1.0 - smoothstep(0.1 * radius, 0.5 * radius, w);
      float dw = d * (1.0 + rag * (0.2 * gradNoise(n * (2.0 / radius), salt)
          + 0.1 * gradNoise(n * (7.0 / radius), salt + 2u)));
      float density = (b.x * b.x) / (decay * decay) * exp(-dw / decay);
      density *= 1.0 - smoothstep(edge - 0.15 * radius - w, edge + w, dw);
      sum += (1.0 - mapSeen) * b.y * density * tint;
    }
    if (mapSeen > 0.0) {
      mat2x3 axes = streetAxes(a.xyz, s.x);
      vec2 uv = vec2(dot(n, axes[0]), dot(n, axes[1])) / s.w * 0.5 + 0.5;
      if (all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
        vec4 t = texelFetch(cityData, ivec2(3, i), 0);
        vec4 f = texelFetch(cityData, ivec2(4, i), 0);
        float lod = clamp(log2(max(0.7 * foot / f.x, 1.0)), 0.0, t.w - 1.0);
        vec2 m = textureLod(cityLights, t.xy + uv * t.z, lod).rg;
        sum += mapSeen * f.y * (m.x * kSodium + m.y * kWarmLed);
      }
    }
  }
  return sum;
}

// Of a highway's light, how much a village along it adds, and their spacing along it (radians, as a
// share of its length: about one every few of its arms' lengths), their radius against its width.
const float kVillageShare = 0.5;
const float kVillageRadius = 12.0;

// The light of the highways at the unit direction `n`, a pixel spanning `foot` radians: the `count`
// records of `cityData` from row `first`, their caps from row `caps`. Each winds gently about the great
// circle between its ends, its light across it a Gaussian widened to the pixel and dimmed to match (its
// light per length stays the same). Lit out of each city (its arms), dark between but for the villages
// along it, each a point of light where its draw falls.
vec3 roadLights(vec3 n, float foot, int first, int count, int caps) {
  vec3 sum = vec3(0.0);
  float w = 1.5 * foot;
  for (int k = 0; k < count; ++k) {
    if (k % kCityGroup == 0 && outsideCap(n, w, caps + k / kCityGroup)) {
      k += kCityGroup - 1;
      continue;
    }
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
    across -= 0.06 * length_ * sin(3.14159 * t) * gradNoise(vec3(t * 2.5, c.w * 1.7, 3.0), 43u);
    float armA = exp(-along / max(c.x, 1e-6));
    float armB = exp(-(length_ - along) / max(c.y, 1e-6));
    float arms = 0.05 + armA + armB;
    float off2 = across * across + max(0.0, -fromA) * max(0.0, -fromA) + max(0.0, -toB) * max(0.0, -toB);
    float line = (a.w / width) * exp(-off2 / (width * width));
    // Villages: one in each stretch where its draw falls, at a point of its own.
    float spacing = max(0.06 * length_, 1.2 * (c.x + c.y));
    float cell = floor(along / spacing);
    float villages = 0.0;
    float vr = kVillageRadius * a.w;
    float vw = sqrt(vr * vr + w * w);
    for (int j = -1; j <= 1; ++j) {
      vec3 h = cellHash(vec3(cell + float(j), c.w, 7.0), 41u);
      if (h.x > 0.6) continue;
      float at = (cell + float(j) + 0.2 + 0.6 * h.y) * spacing;
      float dv2 = across * across + (along - at) * (along - at);
      villages += (0.5 + h.z) * (vr * vr / (vw * vw)) * exp(-dv2 / (vw * vw));
    }
    sum += b.w * (line * arms + kVillageShare * villages) * kSodium;
  }
  return sum;
}
