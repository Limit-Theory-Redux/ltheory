#include fragment
#include math
#include noise
#include planet_detail
#include star_surface
#include draw_block

// What stands over a star's limb, drawn additively on a shell `halo` of its radii round it, seen from outside
// or inside (`StarLook`, `PlanetMaterials.star`):
// - its corona: starlight scattered on along its field's lines, helmets over its middle latitudes, plumes
//   over its poles, whiter as it flares;
// - its chromosphere: a thin rim of hydrogen's red fringed with jets;
// - prominences: cool gas hung in its field, as arches and curtains of fine threads;
// - a swollen star's outer layers, thinning out without an edge, and the dust it has thrown off.
// Each is found along the eye's ray analytically (its closest approach to the star, its crossing of a
// prominence's plane): no marching. What is finer than a pixel fades out.

#define origin (mWorld[3].xyz)  // camera-relative position of the star
#define rStar (drawScale.x)     // the star's radius
#define time (drawUser[0].x)

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;       // its black body's colour (linear, brightest channel 1)
  float glow;       // its surface brightness, by its temperature (the Sun's 1)
  float kelvin;     // its temperature
  float halo;       // the shell's radius / the star's radius
  float seed;       // 0..1
  float activity;   // 0..1: how bright and far its corona reaches
  float flares;     // 0..1 how often and how bright it bursts
  float prominences; // 0..1 its chromosphere's rim, its jets and how many prominences it has
  float oblate;     // how much shorter its poles are than its equator (a share)
  float envelope;   // 0..1 how swollen it is
};

// Hydrogen's red line, the colour of a chromosphere and its prominences.
const vec3 kHAlpha = vec3(1.0, 0.24, 0.32);
const int kProminences = 14;
// The light the star's surface is drawn at (`star.glsl`).
const float kStar = 2.6;

// The prominences over the limb along the ray from `ro` along `rd` (star radii, its axes). Each hangs in a
// plane of its own, which the ray crosses once. `foot`: a pixel's size there (radii).
float prominenceLight(vec3 ro, vec3 rd, float foot, uint salt) {
  float light = 0.0;
  for (int i = 0; i < kProminences; ++i) {
    vec3 h1 = cellHash(vec3(float(i), 21.0, 2.0), salt), h2 = cellHash(vec3(float(i), 22.0, 5.0), salt);
    if (h1.z > prominences) continue;
    float lat = (h1.y - 0.5) * 2.0, lon = h1.x * 6.2832 - time * 0.004;
    vec3 m = vec3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon));
    vec3 east = normalize(cross(vec3(0.0, 1.0, 0.0), m)), north = cross(m, east);
    float turn = (h2.x - 0.5) * 3.0;
    vec3 x = cos(turn) * east + sin(turn) * north, z = cross(m, x);
    float dz = dot(rd, z);
    if (abs(dz) < 0.05) continue;
    float t = -dot(ro, z) / dz;
    vec3 p = ro + rd * t;
    float height = length(p) - 1.0;
    float s = atan(dot(p, x), dot(p, m));  // along it, radians
    float span = mix(0.07, 0.26, h2.y * h2.y), tall = span * mix(0.45, 0.95, h2.z);
    if (t < 0.0 || height < 0.0 || abs(s) > 1.5 * span || height > 1.7 * tall) continue;
    vec2 q = vec2(s / span, height / tall);
    vec3 own = vec3(float(i) * 7.7, 0.0, 0.0);
    q += 0.10 * vec2(gradNoise(vec3(q * 2.1, 1.0) + own, salt + 61u), gradNoise(vec3(q * 2.1, 5.0) + own, salt + 61u));
    float fine = detailFade(foot / tall, 14.0);
    float body, thread;
    if (h1.x > 0.45) {
      // A curtain: threads that hang, under a ragged top
      float top = 0.72 + 0.3 * gradNoise(vec3(q.x * 2.7, 3.0, 0.0) + own, salt + 62u);
      body = smoothstep(top, top - 0.35, q.y) * smoothstep(1.0, 0.75, abs(q.x)) * (0.55 + 0.45 * smoothstep(0.0, 0.3, q.y));
      float sway = 0.7 * gradNoise(vec3(q * 2.3, 8.0) + own, salt + 67u);
      thread = pow(1.0 - abs(gradNoise(vec3(q.x * 9.0 + sway, q.y * 1.6 + time * 0.02, 0.0) + own, salt + 63u)), 4.0)
        * (0.45 + 0.55 * gradNoise(vec3(q * vec2(5.0, 7.0), 2.0) + own, salt + 64u));
    } else {
      // An arch: a bundle of threads from one foot to the other
      float arc = length(vec2(q.x, q.y * (1.0 + 0.25 * q.y))), along = atan(q.y, q.x);
      body = exp(-sq((arc - 0.8) / 0.13)) * (0.6 + 0.6 * smoothstep(0.6, 0.0, q.y));
      thread = pow(1.0 - abs(gradNoise(vec3(arc * 17.0, along * 1.1, 0.0) + own, salt + 65u)), 4.0)
        * (0.6 + 0.5 * gradNoise(vec3(arc * 6.0, along * 4.0 - time * 0.05, 3.0) + own, salt + 66u));
    }
    light += body * (0.10 + mix(0.22, max(thread, 0.0), fine));
  }
  return light;
}

void main() {
  // How far the eye's ray turns from one pixel to the next (taken before any pixel is discarded).
  float pixelTurn = length(fwidth(normalize(pos - eye)));
  // One layer of the shell (it faces inward): from outside its far side, from within all of it.
  if (!gl_FrontFacing) discard;

  // In the star's radii, from its centre.
  vec3 ro = (eye - origin) / rStar;
  vec3 rd = normalize(pos - eye);
  // The ray's closest approach, in a space where a flattened star is round.
  vec3 flat_ = vec3(1.0, 1.0 / (1.0 - oblate), 1.0);
  vec3 o = ro * flat_, v = rd * flat_;
  float ahead = -dot(o, v) / dot(v, v);
  vec3 closest = o + v * max(ahead, 0.0);
  float d = length(closest), h = d - 1.0;
  if (h <= 0.0) discard;  // over its disc, or what the disc hides

  uint salt = uint(seed * 65535.0);
  vec3 q = closest / d;
  float foot = pixelTurn * max(ahead, 0.02);  // a pixel's size at the limb (star radii)
  float turn = time * 0.004;
  vec3 f = vec3(cos(turn) * q.x - sin(turn) * q.z, q.y, sin(turn) * q.x + cos(turn) * q.z);  // fixed to it

  // Flares: now and then a burst, sharp and short.
  float flare = 0.0;
  if (flares > 0.0) {
    float burst = max(0.0, sin(time * 0.23 + seed * 40.0) * sin(time * 0.61 + seed * 13.0));
    flare = flares * pow(burst, 6.0) * 4.0;
  }

  vec3 c = vec3(0.0);
  // It thins to nothing over the whole shell: a fade near the shell's end would show as a circle.
  float edge = sq(clamp((0.97 * halo - d) / (0.97 * halo - 1.0), 0.0, 1.0));

  if (activity > 0.0 && envelope < 0.5) {
    float m = abs(f.y);
    float plume = 0.5 + 0.5 * gradNoise(vec3(f.xz * 9.0, f.y * 3.0 + 0.4 * h), salt + 50u);
    float helmet = sq(max(0.5 + 0.7 * surfaceFbm(f * vec3(1.7, 3.0, 1.7) + vec3(0.0, 0.0, 5.0), 3, salt + 51u), 0.0));
    float ray = 0.7 + 0.6 * gradNoise(f * 13.0 + vec3(0.0, 0.0, 0.35 * d), salt + 53u);
    float fall = 0.35 * pow(d, -2.5) + 1.4 * pow(d, -7.0) + 1.2 * pow(d, -17.0);
    float lines = mix(0.45 + 0.8 * plume * smoothstep(0.55, 0.95, m), (helmet * 2.2 + 0.25) * ray, smoothstep(0.9, 0.4, m));
    c += mix(color, vec3(1.0), min(0.25 * flare, 0.7)) * activity * 0.045 * fall
      * mix(1.0, lines, smoothstep(0.0, 0.5, h)) * (1.0 + flare) * edge;
  }

  if (prominences > 0.0) {
    float jets = 0.5 + 0.5 * gradNoise(f * 330.0 + vec3(time * 0.01), salt + 52u) * detailFade(foot, 330.0);
    float reach = 0.0032 + 0.0035 * jets * jets, seen = max(reach, 0.5 * foot);
    vec3 red = mix(kHAlpha, color, 0.15);
    c += red * (0.5 + 0.5 * prominences) * 0.30 * exp(-h / seen) * (reach / seen);
    if (envelope < 0.5) c += red * 0.55 * prominenceLight(ro, rd, foot, salt) * (1.0 + 0.5 * flare);
  }

  if (envelope > 0.0) {
    float depth = envelopeDepth(q, envelope, salt);
    c += lightAt(kelvin * 0.84, kelvin, color) * 0.55 * (1.0 - exp(-exp(-h / depth * 2.2) * 2.5));
    // Dust clouds stand off it, faintly lit
    float clouds = surfaceFbm(q * 1.5 + 21.0, 5, salt + 40u) + 0.33 * surfaceFbm(closest * 2.6, 4, salt + 41u);
    c += color * vec3(1.0, 0.72, 0.5) * 0.030 * smoothstep(0.4, 1.0, envelope) * smoothstep(0.08, 0.5, clouds)
      * smoothstep(3.2, 0.7, d) / (d * d);
    c *= envelopeDust(closest, envelope, salt);
  }

  c *= glow * kStar;
  if (max(c.r, max(c.g, c.b)) < 1e-4) discard;
  outColor = vec4(c, 1.0);
}
