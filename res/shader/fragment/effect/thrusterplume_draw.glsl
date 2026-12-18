#include fragment
#include math
#include noise
#include dither
#include draw_block

// An engine's exhaust plume as a glowing volume (upstream #720): drawn on a box round it
// (vertex/wvp, the box -1..1 in its own axes: x, y across the plume in half widths, z along it
// from the nozzle at -1 to the tip at 1), each pixel marches the eye's ray through the box and
// adds up the light of the gas it passes, so the plume looks round from every side and deep when
// looked down from behind. Both faces of the box draw (`CullFace.None`): the near face marches
// through the box, and the far face draws only when the eye is inside the box.
//   drawUser[0]: rgb the engine's colour, w throttle (0 .. 1.5)
//   drawUser[1]: xy size (half width, half length), z seconds (wrapped)
//   drawUser[2]: x plume type, y the ship's seed (its own flicker and pulse phase), z steps

in vec3 objPos;

#define engineColor (drawUser[0].xyz)
#define throttle (drawUser[0].w)
#define size (drawUser[1].xy)
#define time (drawUser[1].z)
#define plumeType (drawUser[2].x)
#define seed (drawUser[2].y)
#define steps (drawUser[2].z)

#define TYPE_CHEMICAL 0.0
#define TYPE_ION 1.0
#define TYPE_FUSION 2.0
#define TYPE_BIO 3.0
#define TYPE_AFTERBURNER 4.0
#define TYPE_PULSE 5.0
#define MAX_STEPS 16
// The ceiling a plume's brightest channel eases towards.
#define PEAK 1.6
// The gas's light per half width of path, against the strengths below.
#define GAIN 2.0

bool isType(float k) { return abs(plumeType - k) < 0.5; }

vec3 hot(vec3 c, float whiteness) {
  vec3 h = mix(c, vec3(1.0), whiteness);
  return h * (h / max(avg(h), 1e-3));
}

// A gaussian round the axis of width w, scaled so that a ray across the axis gathers about 1 from
// it (a plume seen side on is as bright as its strengths say, whatever its widths).
float tube(float r2, float w) { return exp(-r2 / (w * w)) / (1.7725 * w); }

// The light the gas gives at a point (per half width of path): `p` in the box's axes, `t` 0 at
// the nozzle to 1 at the tip, `along` the distance from the nozzle in half widths.
vec3 glow(vec3 p, float t, float along, float flicker) {
  // The colour drifts a step round the wheel towards the tip as the gas
  // cools (blue towards violet, orange towards gold), a little more or less
  // for each plume, so a fleet's exhausts are not all one flat colour.
  vec3 turned = vec3(engineColor.b * 0.35 + engineColor.r * 0.65,
                     engineColor.r * 0.35 + engineColor.g * 0.65,
                     engineColor.g * 0.35 + engineColor.b * 0.65);
  float drift = smoothstep(0.2, 1.0, t) * (0.40 + 0.30 * noise(seed * 1.7));
  vec3 ec = mix(engineColor, turned, drift);
  float r2 = dot(p.xy, p.xy);
  float rest = max(1.0 - t, 0.0);
  vec3 c;
  if (isType(TYPE_ION)) {
    // A long, thin, steady blue beam in a faint sheath, motes streaming out along it.
    float core = tube(r2, mix(0.16, 0.07, t)) * pow(rest, 0.9);
    float sheath = tube(r2, 0.38) * pow(rest, 1.6);
    float cell = along * 0.6 - time * 40.0 - seed;
    float id = floor(cell);
    vec2 at = 0.45 * vec2(noise(id * 3.1) - 0.5, noise(id * 7.3) - 0.5);
    float mote = step(0.75, noise(id)) * exp(-pow2((fract(cell) - 0.5) * 5.0))
               * exp(-dot(p.xy - at, p.xy - at) * 120.0) * rest;
    c = hot(ec, 0.55) * core * 1.3 + ec * sheath * 0.8 + hot(ec, 0.7) * mote * 3.0;
  } else if (isType(TYPE_FUSION)) {
    // A blinding narrow jet held in a magnetic nozzle (a bright ring round its root), in a broad
    // faint halo of the drive's colour.
    float core = tube(r2, mix(0.11, 0.05, t)) * pow(rest, 0.7);
    float halo = tube(r2, 0.6) * pow(rest, 3.0);
    float ring = exp(-pow2((t - 0.03) * 60.0)) * exp(-pow2((sqrt(r2) - 0.55) * 10.0)) * 4.0;
    float shimmer = 0.92 + 0.08 * sin(along * 2.0 - time * 60.0 + seed);
    c = vec3(1.0, 0.95, 0.85) * core * 1.1 * shimmer + ec * halo * 1.5 + hot(ec, 0.5) * ring;
  } else if (isType(TYPE_BIO)) {
    // Plasma pushed out in pulses: bulbs that swell and fade as they drift back.
    float bulb = 0.5 + 0.5 * sin(along * 0.35 - time * 9.0 + seed);
    float width = mix(0.3, 0.6, t) * (0.7 + 0.5 * bulb);
    float veins = 0.75 + 0.25 * valueNoise(vec2(along * 0.8 - time * 6.0, (p.x + p.y) * 4.0 + seed));
    c = ec * tube(r2, width) * pow(rest, 1.8) * (0.6 + 1.2 * bulb) * veins
      + hot(ec, 0.6) * tube(r2, 0.12) * pow(rest, 3.0) * 0.5;
  } else if (isType(TYPE_AFTERBURNER)) {
    // A short, wide, ragged flame, orange where it leaves the hot core, with shock diamonds.
    float turbulence = valueNoise(vec2(along * 0.9 - time * 35.0, (p.x - p.y) * 3.0 + seed));
    float width = mix(0.4, 0.7, t) * (0.85 + 0.3 * turbulence);
    vec3 fire = mix(hot(ec, 0.7), vec3(1.6, 0.55, 0.12), smoothstep(0.1, 0.6, t));
    float diamonds = 1.0 + 2.0 * pow(max(0.0, cos(along * 1.4)), 8.0) * step(t, 0.5);
    c = fire * tube(r2, width) * pow(rest, 1.4) * (1.2 + 0.9 * turbulence)
      + vec3(1.0, 0.9, 0.8) * tube(r2, 0.12) * pow(rest, 3.0) * diamonds * 0.8;
  } else if (isType(TYPE_PULSE)) {
    // Bright rings fired back down a faint column, a few a second.
    float rings = pow(max(0.0, sin(along * 0.5 - time * 18.0 + seed)), 12.0)
                * exp(-pow2((sqrt(r2) - mix(0.2, 0.55, t)) * 9.0)) * pow(rest, 1.2) * 4.0;
    c = ec * tube(r2, 0.3) * pow(rest, 2.0) * 0.6 + hot(ec, 0.6) * rings;
  } else {
    // Chemical (the default): a white-hot core narrowing away from the nozzle, bright shock
    // diamonds along it, inside a softer envelope that cools towards the tip.
    float core = tube(r2, mix(0.2, 0.05, t)) * pow(rest, 1.8);
    float envelope = tube(r2, mix(0.55, 0.32, t)) * pow(rest, 2.4);
    float diamonds = 1.0 + 1.6 * pow(max(0.0, cos(along * 1.1 - time * 2.0)), 10.0) * step(t, 0.55);
    vec3 cool = mix(ec, ec * vec3(1.15, 0.8, 0.7), smoothstep(0.2, 0.9, t));
    c = cool * envelope * 1.6 + mix(ec, vec3(1.0), 0.65) * core * diamonds * 1.4;
    c *= flicker;
  }
  // The gas fades out before the box's sides and its tip, so its edges never show.
  return c * (1.0 - smoothstep(0.75, 1.0, sqrt(r2))) * (1.0 - smoothstep(0.9, 1.0, t));
}

void main() {
  // The eye in the box's axes: mWorld's columns are its axes, scaled by the box's half sizes.
  vec3 centre = mWorld[3].xyz;
  vec3 ax = mWorld[0].xyz, ay = mWorld[1].xyz, az = mWorld[2].xyz;
  vec3 e = eye - centre;
  vec3 ro = vec3(dot(e, ax) / dot(ax, ax), dot(e, ay) / dot(ay, ay), dot(e, az) / dot(az, az));
  // The ray from the eye to this pixel's point of the box: s 0 at the eye, 1 at the point.
  vec3 rd = objPos - ro;
  vec3 inv = 1.0 / (rd + vec3(1e-9));
  vec3 a = (-1.0 - ro) * inv, b = (1.0 - ro) * inv;
  vec3 lo = min(a, b), hi = max(a, b);
  float s0 = max(max(lo.x, lo.y), lo.z);
  float s1 = min(min(hi.x, hi.y), hi.z);
  // On the far face with the eye outside the box, the near face has drawn this ray.
  bool near = abs(s0 - 1.0) < abs(s1 - 1.0);
  if (!near && s0 > 0.0) discard;
  s0 = max(s0, 0.0);
  if (s1 <= s0) discard;

  // The march: path length in half widths (the gas's light is per half width), a dithered start
  // so the few steps blend into a smooth gradient.
  float n = clamp(steps, 1.0, float(MAX_STEPS));
  float ds = (s1 - s0) / n;
  vec3 rdw = rd * vec3(1.0, 1.0, size.y / max(size.x, 1e-6));
  float dl = ds * length(rdw);
  float j = ditherAt(gl_FragCoord.xy);
  float flicker = 0.9 + 0.1 * noise(vec2(floor(time * 30.0) + seed, 0.0));
  float lengthInWidths = size.y / max(size.x, 1e-6);
  vec3 c = vec3(0.0);
  for (int i = 0; i < MAX_STEPS; i++) {
    if (float(i) >= n) break;
    vec3 p = ro + rd * (s0 + (float(i) + j) * ds);
    float t = p.z * 0.5 + 0.5;
    c += glow(p, t, t * 2.0 * lengthInWidths, flicker);
  }
  c *= dl * GAIN;
  // Looking down the plume gathers its whole length: its brightest channel eases towards a ceiling,
  // the others with it, so a plume seen end on is a hot centre fading out through its colour
  // rather than a disc burnt white.
  float peak = max(max(c.r, c.g), c.b);
  c *= 1.0 / (1.0 + peak / PEAK);
  c *= 0.25 + 0.75 * clamp(throttle, 0.0, 1.5);
  outColor = vec4(c, 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
