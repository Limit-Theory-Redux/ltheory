#include common
#include math
#include galaxy_params

/* What a galaxy is made of, seen straight down its axis (`Modules/Map/Render/GalaxyPicture`, over
   `vertex/fullscreen_ndc`): x its old stars, y its young ones, z the hydrogen they light, w its dust (the
   optical depth straight through it). All of it lies where the galaxy's systems do: on the arms, bar, ring
   and clusters they are placed by, with the noise that scales them there (`galaxyField`). Made once a
   galaxy, in tiles; `fragment/map/galaxy` looks at it.

   Gas gathers where stars turning round the galaxy run into an arm: dust lies in a thin lane on the arm's
   inner side, stars are born behind it (their hydrogen glows red), the young blue ones light the arm past
   that, and old warm ones make the disc, the bar and the core. A bar's own two lanes run along the side it
   turns towards. */

in vec2 uv;

layout(location = 0) out vec4 outColor;

#group 2
uniform sampler2D galaxyField; // x: the noise that scales the density

uint hash1(uint x) {
  x = x * 747796405u + 2891336453u;
  uint w = ((x >> ((x >> 28u) + 4u)) ^ x) * 277803737u;
  return (w >> 22u) ^ w;
}

uint hash3(int x, int y, int z, uint s) {
  return hash1(uint(x) + hash1(uint(y) + hash1(uint(z) + s)));
}

float unit(uint h) {
  return float(h & 0xffffffu) / 16777216.0;
}

// Gradient noise about 0, of the seed `s`.
float corner(int x, int y, int z, vec3 d, uint s) {
  uint h = hash3(x, y, z, s) & 15u;
  float u = h < 8u ? d.x : d.y;
  float v = h < 4u ? d.y : (h == 12u || h == 14u ? d.x : d.z);
  return ((h & 1u) == 0u ? u : -u) + ((h & 2u) == 0u ? v : -v);
}

float noiseOf(vec3 p, uint s) {
  vec3 c = floor(p);
  vec3 f = p - c;
  int x = int(c.x);
  int y = int(c.y);
  int z = int(c.z);
  vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  float a = mix(corner(x, y, z, f, s), corner(x + 1, y, z, f - vec3(1.0, 0.0, 0.0), s), u.x);
  float b = mix(corner(x, y + 1, z, f - vec3(0.0, 1.0, 0.0), s),
                corner(x + 1, y + 1, z, f - vec3(1.0, 1.0, 0.0), s), u.x);
  float d = mix(corner(x, y, z + 1, f - vec3(0.0, 0.0, 1.0), s),
                corner(x + 1, y, z + 1, f - vec3(1.0, 0.0, 1.0), s), u.x);
  float e = mix(corner(x, y + 1, z + 1, f - vec3(0.0, 1.0, 1.0), s),
                corner(x + 1, y + 1, z + 1, f - vec3(1.0, 1.0, 1.0), s), u.x);
  return mix(mix(a, b, u.y), mix(d, e, u.y), u.z);
}

float cloudy(vec3 p, int octaves, uint s) {
  float v = 0.0;
  float a = 0.5;
  for (int i = 0; i < octaves; i++) {
    v += a * noiseOf(p, s + uint(i) * 17u);
    p = p * 2.03 + 11.3;
    a *= 0.55;
  }
  return v;
}

// Thin threads, 0..1: each finer one only where the coarser ones are.
float threads(vec3 p, int octaves, uint s) {
  float v = 0.0;
  float a = 0.55;
  float keep = 1.0;
  for (int i = 0; i < octaves; i++) {
    float n = max(1.0 - abs(noiseOf(p, s + uint(i) * 31u)) * 1.5, 0.0);
    n *= n;
    v += a * n * keep;
    keep = clamp(n * 1.4, 0.0, 1.0);
    p = p * 2.17 + 7.7;
    a *= 0.5;
  }
  return v;
}

// Soft spots of many sizes, few of them large: `keep` is the share of cells that hold one.
float spots(vec2 p, float cells, float keep, float size, uint s) {
  vec2 q = p * cells;
  vec2 c = floor(q);
  float v = 0.0;
  for (int j = -1; j <= 1; j++) {
    for (int i = -1; i <= 1; i++) {
      int x = int(c.x) + i;
      int y = int(c.y) + j;
      uint h = hash3(x, y, 7, s);
      if (unit(h) > keep) continue;
      float m = unit(hash1(h + 3u));
      float r = size * (0.35 + 0.65 * m * m);
      vec2 d = q - vec2(float(x), float(y)) - 0.15 - 0.7 * vec2(unit(hash1(h + 1u)), unit(hash1(h + 2u)));
      v += (0.25 + m * m * m) * exp(-dot(d, d) / (r * r));
    }
  }
  return v;
}

// The galaxy runs out well before the picture's edge.
float rim(float r) {
  float x = 1.0 - smoothstep(0.45, 1.35, r);
  return x * x * (2.0 - x);
}

// The arms' angle at a radius: the systems' own, joined to the bar's ends where there is a bar.
float armAngle(float r) {
  float a = gArmsB.y + gArms.z * r;
  if (gBar.x > 0.0) a += gArmsB.z * (1.0 - smoothstep(gBar.y * 0.95, gBar.y + gArmsB.w, r));
  return a;
}

vec4 madeOf(vec2 p, float m) {
  uint s = uint(gSeed.x);
  float r = length(p);
  float th = atan(p.y, p.x);
  float gas = gLook.x;
  float dusty = gLook.y;
  float youth = gLook.z;
  bool armed = gArms.x > 0.0;
  bool ringed = gRing.x > 0.0;
  // Turned back by the arms' winding: what is even here is drawn out along the arms there.
  float ph = th - (armed ? armAngle(r) : gLook.w * r);
  float loose = th - (armed ? 0.95 : 0.35 * gLook.w) * log(r + 0.04);
  vec2 q = vec2(cos(loose), sin(loose));
  float slow = cloudy(vec3(q * 1.6, r * 3.0), 4, s);
  float mid = cloudy(vec3(q * r * 10.0, 3.0 + 0.5 * slow), 6, s + 100u);
  float fine = cloudy(vec3(p * 34.0, 4.0), 6, s + 200u);
  float e = rim(r);
  float rd = r;
  if (!armed && !ringed) {
    // No turning order: its disc is torn and lies off its middle.
    vec2 lop = (vec2(unit(hash1(s + 5u)), unit(hash1(s + 6u))) - 0.5) * 0.30;
    vec2 torn = vec2(cloudy(vec3(p * 1.7, 21.0), 4, s + 11u), cloudy(vec3(p * 1.7, 27.0), 4, s + 12u)) * 0.75;
    rd = length(p + lop + torn);
    e *= rim(rd * 1.12);
  }
  float disc = gDisc.x * 0.62 * exp(-rd / (gDisc.y * 0.62)) * e;
  float old = disc * mix(1.0, m, 0.4) * (armed ? 0.42 : 1.0);
  float young = 0.0;
  float births = 0.0;
  float tau = 0.0;

  if (armed) {
    float width = gArms.w;
    float x = ph * gArms.y / TAU - 0.035 + 0.12 * slow + 0.10 * mid + 0.02 * fine;
    float d = x - floor(x + 0.5); // from the arm's crest, in gaps between arms; above 0 on its inner side
    float start = gBar.x > 0.0 ? smoothstep(gBar.y * 0.72, gBar.y * 1.05, r) : smoothstep(0.03, 0.16, r);
    float env = gArms.x * exp(-r / (gArmsB.x * 0.9)) * e;
    float broad = gauss(d / width);
    float crest = gauss((d + 0.045) / (width * 0.60));
    float cloud = exp(3.6 * mid + 3.4 * fine - 0.75);
    old += 0.15 * env * broad * mix(start, 1.0, 0.35);
    young = env * m * start * (1.15 * crest * cloud + 0.16 * broad * exp(3.0 * mid + 2.0 * fine))
      * (1.0 - 0.80 * smoothstep(0.02, 0.10, d));
    // Between the arms: short torn pieces of arms.
    young += 0.26 * env * start * m
      * exp(6.0 * cloudy(vec3(q * r * 8.0, 9.0), 7, s + 300u) + 2.6 * fine - 1.8);
    births = 1.2 * env * m * start * gauss((d + 0.005) / (width * 0.36)) * smoothstep(0.0, 0.34, mid + 0.6 * fine);
    // The dust: a lane of threads in a thin veil, on the arm's inner side.
    float reach = exp(-r / (gArmsB.x * 1.3)) * e * start;
    float at = width * 0.52 + 0.03 * cloudy(vec3(q * 9.0, r * 16.0), 4, s + 400u);
    float lane = exp(-pow2((d - at) / (d > at ? 0.030 : 0.046)));
    float veil = exp(-pow2((d - at) / 0.085));
    float knot = threads(vec3(q * r * 26.0, 6.0 + mid), 6, s + 450u);
    tau += reach * exp(1.6 * mid) * m
      * (6.0 * lane * (0.25 + 2.0 * smoothstep(0.32, 0.90, knot)) + 3.4 * veil * smoothstep(0.52, 0.95, knot));
    // Feathers: threads that leave the lane outward through the arm, more open than it.
    float fw = th - 0.42 * gArms.z * r;
    float feather = threads(vec3(cos(fw) * r * 19.0, sin(fw) * r * 19.0, 0.9 * mid), 5, s + 500u);
    tau += 4.0 * reach * smoothstep(0.50, 0.95, feather) * smoothstep(-0.34, -0.05, d)
      * (1.0 - smoothstep(at, at + 0.12, d));
  }

  if (gBar.x > 0.0) {
    vec2 dir = vec2(cos(gBar.w), sin(gBar.w));
    float u = dot(p, dir) / gBar.y;
    float v = (p.y * dir.x - p.x * dir.y) / gBar.y;
    float w = gBar.z / gBar.y;
    float lens = 1.0 - pow2(u / 1.32) - pow2(v / 0.40);
    old += gBar.x * (0.62 * exp(-0.5 * (pow2(u * 0.5) + pow2(pow2(u)) * 2.4 + pow2(v / (w * 0.95))))
      + 0.12 * pow(max(lens, 0.0), 1.5) + 0.07 * exp(-r / (gBar.y * 0.9)) * e);
    // Its two lanes, on the side it turns towards: off its crest, curling in to the core and out to the arm's.
    float side = u > 0.0 ? 1.0 : -1.0;
    float au = abs(u);
    float bend = 0.10 * cloudy(vec3(u * 3.0, v * 3.0, 2.0), 5, s + 600u);
    float at = -side * (0.055 + 0.13 * smoothstep(0.05, 0.75, au) + 0.12 * smoothstep(0.8, 1.15, au)) + bend;
    float wide = 0.014 + 0.020 * au;
    float torn = threads(vec3(u * 9.0, v * 17.0, 1.0 + mid), 6, s + 650u);
    float lane = exp(-pow2((v - at) / wide)) * smoothstep(0.02, 0.14, au) * (1.0 - smoothstep(1.0, 1.25, au));
    float web = threads(vec3(u * 3.0 + v * side * 3.0, v * 7.0, 5.0), 4, s + 700u);
    tau += gas * (5.6 * lane * (0.25 + 1.8 * smoothstep(0.3, 0.95, torn))
      + 0.55 * exp(-pow2((v - at) / (wide * 3.2))) * smoothstep(0.05, 0.3, au) * (1.0 - smoothstep(0.95, 1.25, au))
      + 1.3 * smoothstep(0.45, 1.0, web) * exp(-pow2((v - at) / 0.22)) * (1.0 - smoothstep(0.9, 1.3, au)));
  }

  if (ringed) {
    float d = (r - gRing.y - 0.02 * slow) / gRing.z;
    float broad = gauss(d);
    float crest = gauss((d - 0.05) / 0.55);
    float arc = exp(3.2 * cloudy(vec3(q * 2.2, r * 2.0 + 6.0), 4, s + 330u));
    old += 0.10 * gRing.x * broad;
    young += gRing.x * m * (0.42 * crest * arc * exp(4.2 * mid + 3.2 * fine - 0.9) + 0.05 * broad * exp(2.5 * mid));
    births += 0.32 * gRing.x * m * crest * smoothstep(0.0, 0.35, mid + 0.5 * fine);
    float web = threads(vec3(q * 6.0, r * 9.0), 4, s + 500u);
    tau += 1.3 * broad * smoothstep(0.45, 1.0, web) + 0.9 * gauss((d + 0.75) / 0.25) * exp(1.8 * mid + fine);
  }

  if (gClusters.x > 0.0) {
    // Star clouds: the clusters' places, torn by the gas that feeds them.
    vec2 t = p + vec2(cloudy(vec3(p * 3.2, 1.0), 5, s + 800u), cloudy(vec3(p * 3.2, 5.0), 5, s + 801u))
      * gClusters.y * 2.2;
    float all = 0.0;
    float hot = 0.0;
    float heart = 0.0;
    int count = int(gClusters.z);
    for (int i = 0; i < count; i++) {
      vec2 off = t - gCentre[i].xy;
      float d2 = dot(off, off) / pow2(gClusters.y);
      float g = gCentre[i].w * (exp(-0.62 * d2) + 0.30 * exp(-0.16 * d2)) * rim(r);
      all += g;
      hot += g * mix(0.35, 1.0, unit(hash1(s + uint(i) * 77u)));
      heart += gCentre[i].w * exp(-2.2 * d2);
    }
    float cloud = exp(4.4 * cloudy(vec3(t * 5.0, 2.0), 7, s + 810u) + 3.0 * fine - 0.5);
    old += gClusters.x * (0.07 * all + 0.08 * heart);
    young += gClusters.x * m * 0.17 * hot * cloud;
    births += gClusters.x * 0.26 * hot * m * smoothstep(0.05, 0.40, mid + 0.6 * fine);
    float web = threads(vec3(t * 5.0, 8.0), 5, s + 820u);
    tau += dusty * 1.6 * smoothstep(0.42, 0.95, web) * smoothstep(0.05, 0.7, all) * m;
  }

  if (!armed && !ringed && gas > 0.0) {
    // A disc without arms: patches of young stars wherever its gas has gathered.
    float patches = exp(8.5 * cloudy(vec3(p * 2.2 + 0.4 * mid, 2.0), 7, s + 900u) + 2.8 * fine - 1.3);
    young += disc * youth * m * m * patches * 0.75;
    births += 0.5 * disc * youth * m * smoothstep(0.1, 0.45, mid + 0.5 * fine);
    tau += dusty * 1.8 * disc * smoothstep(0.5, 1.0, threads(vec3(p * 5.0, 3.0), 5, s + 910u));
  }

  if (gas > 0.0) {
    // Thin dust all through the disc, and what is left of it past the stars.
    float web = threads(vec3(q * r * 14.0, 4.0 + 0.8 * mid), 6, s + 1000u);
    tau += dusty * (exp(-r / 0.55) * e * (0.10 + 2.1 * smoothstep(0.48, 1.0, web))
      + 0.20 * (1.0 - smoothstep(0.85, 1.36, r)));
  }

  // Young stars are born in groups, and light the gas they came from.
  young *= 0.30 + 1.30 * (0.8 * spots(p, 60.0, 0.5, 0.30, s + 41u) + 1.3 * spots(p, 150.0, 0.6, 0.34, s + 42u)
    + 2.0 * spots(p, 300.0, 0.6, 0.42, s + 43u));
  float glow = 0.8 * spots(p, 42.0, 0.35, 0.30, s + 51u) + spots(p, 90.0, 0.45, 0.36, s + 52u)
    + spots(p, 170.0, 0.5, 0.40, s + 53u);
  return vec4(old, young * youth, births * (glow * 1.7 + 0.16) * youth, tau * dusty);
}

void main() {
  // Half floats: nothing in it may leave their range.
  outColor = clamp(madeOf((uv * 2.0 - 1.0) * GALAXY_REACH, textureLod(galaxyField, uv, 0.0).x), 0.0, 1000.0);
}
