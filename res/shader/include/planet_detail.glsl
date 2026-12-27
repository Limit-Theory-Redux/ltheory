#ifndef include_planet_detail
#define include_planet_detail

/* -- Planet surface detail -------------------------------------------------------
   Detail finer than a planet's baked surface map, from noise over the unit sphere,
   added per pixel. Every layer fades out where the pixel's footprint over the
   surface (radians) grows past a fraction of its wavelength, so nothing aliases,
   tiles or shimmers, and a body seen from afar pays for none of it. The hashes
   are integer ones (pcg3d): sine hashes lose their precision at these frequencies.
---------------------------------------------------------------------------------- */

// Jarzynski and Olano's pcg3d: three well mixed words from three.
uvec3 pcg3d(uvec3 v) {
  v = v * 1664525u + 1013904223u;
  v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
  v ^= v >> 16u;
  v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
  return v;
}

// Three values in 0..1 for the integer cell `c`, salted.
vec3 cellHash(vec3 c, uint salt) {
  return vec3(pcg3d(uvec3(ivec3(c)) + uvec3(salt, salt * 7u, salt * 13u))) * (1.0 / 4294967295.0);
}

// Gradient noise, about -1..1, smooth to its second derivative (quintic fade), at the place `f` (0..1)
// within the lattice cell `i` (whole numbers).
float gradNoiseAt(vec3 i, vec3 f, uint salt) {
  vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  float n000 = dot(cellHash(i, salt) * 2.0 - 1.0, f);
  float n100 = dot(cellHash(i + vec3(1.0, 0.0, 0.0), salt) * 2.0 - 1.0, f - vec3(1.0, 0.0, 0.0));
  float n010 = dot(cellHash(i + vec3(0.0, 1.0, 0.0), salt) * 2.0 - 1.0, f - vec3(0.0, 1.0, 0.0));
  float n110 = dot(cellHash(i + vec3(1.0, 1.0, 0.0), salt) * 2.0 - 1.0, f - vec3(1.0, 1.0, 0.0));
  float n001 = dot(cellHash(i + vec3(0.0, 0.0, 1.0), salt) * 2.0 - 1.0, f - vec3(0.0, 0.0, 1.0));
  float n101 = dot(cellHash(i + vec3(1.0, 0.0, 1.0), salt) * 2.0 - 1.0, f - vec3(1.0, 0.0, 1.0));
  float n011 = dot(cellHash(i + vec3(0.0, 1.0, 1.0), salt) * 2.0 - 1.0, f - vec3(0.0, 1.0, 1.0));
  float n111 = dot(cellHash(i + vec3(1.0, 1.0, 1.0), salt) * 2.0 - 1.0, f - vec3(1.0, 1.0, 1.0));
  return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
             mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z) * 1.6;
}

// Gradient noise at `p`.
float gradNoise(vec3 p, uint salt) {
  return gradNoiseAt(floor(p), fract(p), salt);
}

// Gradient noise as `gradNoiseAt` (x, the same value) with its gradient (yzw).
vec4 gradNoiseDAt(vec3 i, vec3 f, uint salt) {
  vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  vec3 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
  vec3 g000 = cellHash(i, salt) * 2.0 - 1.0;
  vec3 g100 = cellHash(i + vec3(1.0, 0.0, 0.0), salt) * 2.0 - 1.0;
  vec3 g010 = cellHash(i + vec3(0.0, 1.0, 0.0), salt) * 2.0 - 1.0;
  vec3 g110 = cellHash(i + vec3(1.0, 1.0, 0.0), salt) * 2.0 - 1.0;
  vec3 g001 = cellHash(i + vec3(0.0, 0.0, 1.0), salt) * 2.0 - 1.0;
  vec3 g101 = cellHash(i + vec3(1.0, 0.0, 1.0), salt) * 2.0 - 1.0;
  vec3 g011 = cellHash(i + vec3(0.0, 1.0, 1.0), salt) * 2.0 - 1.0;
  vec3 g111 = cellHash(i + vec3(1.0, 1.0, 1.0), salt) * 2.0 - 1.0;
  float n000 = dot(g000, f);
  float n100 = dot(g100, f - vec3(1.0, 0.0, 0.0));
  float n010 = dot(g010, f - vec3(0.0, 1.0, 0.0));
  float n110 = dot(g110, f - vec3(1.0, 1.0, 0.0));
  float n001 = dot(g001, f - vec3(0.0, 0.0, 1.0));
  float n101 = dot(g101, f - vec3(1.0, 0.0, 1.0));
  float n011 = dot(g011, f - vec3(0.0, 1.0, 1.0));
  float n111 = dot(g111, f - vec3(1.0, 1.0, 1.0));
  float a0 = mix(n000, n100, u.x), a1 = mix(n010, n110, u.x);
  float b0 = mix(n001, n101, u.x), b1 = mix(n011, n111, u.x);
  float a = mix(a0, a1, u.y), b = mix(b0, b1, u.y);
  float value = mix(a, b, u.z) * 1.6;
  // The corners' gradients blended as their values are, and the blend's own change across the cell.
  vec3 g = mix(mix(mix(g000, g100, u.x), mix(g010, g110, u.x), u.y),
               mix(mix(g001, g101, u.x), mix(g011, g111, u.x), u.y), u.z);
  float dx = mix(mix(n100 - n000, n110 - n010, u.y), mix(n101 - n001, n111 - n011, u.y), u.z);
  float dy = mix(a1 - a0, b1 - b0, u.z);
  float dz = b - a;
  return vec4(value, (g + du * vec3(dx, dy, dz)) * 1.6);
}

// How much of a layer of `freq` cycles a radian shows at the footprint `foot` (radians): all of it while its
// wavelength spans several pixels, none once a pixel covers more than half a wave.
float detailFade(float foot, float freq) {
  return 1.0 - smoothstep(0.12, 0.45, foot * freq);
}

// Rough ground from `freq` cycles a radian up, at the unit direction `n`: x its height in radians over the
// surface (each octave as high as a fraction of its wavelength: as rough at every scale), y its shade (about
// -1..1). Octaves stop where the footprint `foot` hides them.
vec2 rockDetail(vec3 n, float freq, float foot, uint salt) {
  vec2 d = vec2(0.0);
  float amp = 1.0;
  for (int i = 0; i < 6; ++i) {
    float fade = detailFade(foot, freq);
    if (fade <= 0.0) break;
    float g = gradNoise(n * freq, salt + uint(i));
    d.x += fade * g * 0.12 / freq;
    d.y += fade * amp * g;
    amp *= 0.6;
    freq *= 2.13;
  }
  return d;
}

// The ground's shade finer than a planet's baked map at the unit direction `n` (about -1..1, 0 on average), as fine as
// the footprint `foot` shows it: every octave as strong as the last, so it is as varied at one distance as at another
// and no size stands out, each one's place moved along by the coarser ones, so its patches trail off as ground does.
// It ends some hundred metres wide on an Earth, where what the ground is made of shows.
float groundShade(vec3 n, float foot, uint salt) {
  float shade = 0.0, freq = 90.0;
  for (int i = 0; i < 6; ++i) {
    float fade = detailFade(foot, freq);
    if (fade <= 0.0) break;
    shade += fade * gradNoise(n * freq + 0.7 * shade, salt + uint(i));
    freq *= 2.17;
  }
  return 0.6 * shade;
}

// A point over the unit sphere held as two parts, `hi + lo`: `hi` with at most 12 significant bits, so its
// product with a detail frequency (`kPlanetDetailFreq`, `kPlanetCraterFreq`, as few bits) is exact, and
// `lo` small, so its own product keeps a float's precision. Lattice places found from it
// (`planetLattice`) hold far finer than a float on the sphere itself, which resolves about 6e-8 of it.
// The terrain's patches give their centre so (from double precision) and their offset from it; a point
// held as a plain float has `lo` 0 and no more than a float's precision.
struct PlanetPoint {
  vec3 hi;
  vec3 lo;
};

PlanetPoint planetPoint(vec3 p) {
  return PlanetPoint(p, vec3(0.0));
}

// A value the compiler may not fold into the sums round it: fast math may reorder additions, and adding a
// large term before another's whole part is taken off loses the fraction's precision. `x` is a fraction
// (0..1), so the bound never changes it.
vec3 planetFraction(vec3 x) {
  return min(x, vec3(2.0));
}

// The lattice cell (whole numbers) and the place within it (0..1) of `p * freq + so`.
void planetLattice(PlanetPoint p, float freq, vec3 so, out vec3 cell, out vec3 place) {
  vec3 x = p.hi * freq;
  vec3 c = floor(x);
  vec3 soCell = floor(so);
  vec3 f = planetFraction(x - c) + planetFraction(so - soCell) + p.lo * freq;
  vec3 carry = floor(f);
  cell = c + soCell + carry;
  place = f - carry;
}

// As `planetLattice` for any frequency `freq` and an offset of any size `offset` (constant over a patch:
// rounding it shifts the whole field alike) plus `small`, a term that varies over the surface but stays
// modest. The frequency's top bits, times the point's 12, are exact; the rest of the product is small.
void planetLatticeAt(PlanetPoint p, float freq, vec3 offset, vec3 small, out vec3 cell, out vec3 place) {
  float unit = exp2(floor(log2(freq)) - 10.0);
  float top = round(freq / unit) * unit;
  vec3 x = p.hi * top;
  vec3 c = floor(x);
  vec3 offsetCell = floor(offset);
  vec3 f = planetFraction(x - c) + planetFraction(offset - offsetCell) + (p.hi * (freq - top) + p.lo * freq + small);
  vec3 carry = floor(f);
  cell = c + offsetCell + carry;
  place = f - carry;
}

// `rockDetail` at a precise point: x the same height; yzw the slope (radians up a radian along) of its waves
// up to some tens of pixels long; `shade` its shade. Longer ones would light a mesh as hills it does not have.
vec4 rockDetailD(PlanetPoint p, float freq, float foot, uint salt, out float shade) {
  vec4 d = vec4(0.0);
  shade = 0.0;
  float amp = 1.0;
  for (int i = 0; i < 6; ++i) {
    float fade = detailFade(foot, freq);
    if (fade <= 0.0) break;
    vec3 cell, place;
    planetLatticeAt(p, freq, vec3(0.0), vec3(0.0), cell, place);
    vec4 g = gradNoiseDAt(cell, place, salt + uint(i));
    d += fade * 0.12 * vec4(g.x / freq, (1.0 - detailFade(8.0 * foot, freq)) * g.yzw);
    shade += fade * amp * g.x;
    amp *= 0.6;
    freq *= 2.13;
  }
  return d;
}

// The borders of a cellular field round `p` (cell units): the distance to the nearest one, half the gap
// between the nearest and next nearest cell centres, and a value of the nearest cell's own.
vec2 cellBorder(vec3 p, uint salt) {
  vec3 f = floor(p);
  float d1 = 1e30, d2 = 1e30, id = 0.0;
  for (int x = -1; x <= 1; ++x)
  for (int y = -1; y <= 1; ++y)
  for (int z = -1; z <= 1; ++z) {
    vec3 c = f + vec3(float(x), float(y), float(z));
    vec3 h = cellHash(c, salt);
    vec3 r = c + 0.1 + 0.8 * h;
    vec3 dv = p - r;
    float d = dot(dv, dv);
    if (d < d1) { d2 = d1; d1 = d; id = h.z; } else if (d < d2) { d2 = d; }
  }
  return vec2(0.5 * (sqrt(d2) - sqrt(d1)), id);
}

// A normal turned by a height field over the surface (Mikkelsen's surface gradient, from the screen-space
// derivatives of the position `p` and the height `h`, both in world units): the bump of detail no map holds.
vec3 bumped(vec3 N, vec3 p, float h) {
  vec3 dpdx = dFdx(p), dpdy = dFdy(p);
  float dhdx = dFdx(h), dhdy = dFdy(h);
  vec3 r1 = cross(dpdy, N), r2 = cross(N, dpdx);
  float det = dot(dpdx, r1);
  vec3 grad = sign(det) * (dhdx * r1 + dhdy * r2);
  return normalize(abs(det) * N - grad);
}

#endif
