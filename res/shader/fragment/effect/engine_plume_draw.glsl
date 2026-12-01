#include fragment
#include fog
#include math
#include noise
#include draw_block

// An engine's exhaust plume, on an axis billboard (vertex/billboard/axis_draw): uv.x across it,
// uv.y along it (-1 at the nozzle, 1 at the tip). Its look follows its drive's type
// (`Enums.PlumeType`); its length and brightness follow the throttle (the caller sizes it;
// `throttle` dims it). Drawn additively.
//   drawUser[0]: rgb the engine's colour, w throttle (0 .. 1)
//   drawUser[1]: xy size (half width, half length) for the vertex shader, z seconds (wrapped)
//   drawUser[2]: x plume type, y the ship's seed (its own flicker and pulse phase)

#define engineColor (drawUser[0].xyz)
#define throttle (drawUser[0].w)
#define size (drawUser[1].xy)
#define time (drawUser[1].z)
#define plumeType (drawUser[2].x)
#define seed (drawUser[2].y)

#define TYPE_CHEMICAL 0.0
#define TYPE_ION 1.0
#define TYPE_FUSION 2.0
#define TYPE_BIO 3.0
#define TYPE_AFTERBURNER 4.0
#define TYPE_PULSE 5.0

bool isType(float k) { return abs(plumeType - k) < 0.5; }

vec3 hot(vec3 c, float whiteness) {
  vec3 h = mix(c, vec3(1.0), whiteness);
  return h * (h / max(avg(h), 1e-3));
}

void main() {
  float t = uv.y * 0.5 + 0.5;  // 0 at the nozzle, 1 at the tip
  float x = uv.x;
  // Distance from the nozzle in half widths, for patterns that keep their pitch at any length.
  float along = t * size.y * 2.0 / max(size.x, 1e-6);
  vec3 c = vec3(0.0);

  if (isType(TYPE_ION)) {
    // An ion drive: a long, thin, steady blue beam, with faint motes streaming out.
    float coreWidth = mix(0.18, 0.08, t);
    float core = exp(-(x * x) / (coreWidth * coreWidth)) * pow(max(1.0 - t, 0.0), 0.9);
    float sheath = exp(-(x * x) / 0.16) * pow(max(1.0 - t, 0.0), 1.6);
    float cell = along * 0.6 - time * 40.0 - seed;
    float mote = step(0.75, noise(floor(cell))) * exp(-pow2((fract(cell) - 0.5) * 5.0))
               * exp(-pow2((x - 0.5 * (noise(floor(cell) * 3.1) - 0.5)) * 10.0)) * (1.0 - t);
    c = hot(engineColor, 0.55) * core * 3.5 + engineColor * sheath * 1.2 + hot(engineColor, 0.7) * mote * 1.5;
  } else if (isType(TYPE_FUSION)) {
    // A fusion torch: a blinding narrow jet held in a magnetic nozzle (a bright ring at its root),
    // with a broad faint halo of the drive's colour.
    float coreWidth = mix(0.12, 0.05, t);
    float core = exp(-(x * x) / (coreWidth * coreWidth)) * pow(max(1.0 - t, 0.0), 0.7);
    float halo = exp(-(x * x) / 0.45) * pow(max(1.0 - t, 0.0), 3.0);
    float ring = exp(-pow2((t - 0.03) * 60.0)) * exp(-pow2((abs(x) - 0.55) * 8.0));
    float shimmer = 0.92 + 0.08 * sin(along * 2.0 - time * 60.0 + seed);
    c = vec3(1.0, 0.95, 0.85) * core * 5.0 * shimmer + engineColor * halo * 1.4 + hot(engineColor, 0.5) * ring * 2.5;
  } else if (isType(TYPE_BIO)) {
    // A grown drive: plasma pushed out in pulses, bulbs that swell and fade as they drift back.
    float phase = along * 0.35 - time * 9.0 + seed;
    float bulb = 0.5 + 0.5 * sin(phase);
    float width = mix(0.35, 0.75, t) * (0.7 + 0.5 * bulb);
    float body = exp(-(x * x) / (width * width)) * pow(max(1.0 - t, 0.0), 1.8);
    float veins = 0.75 + 0.25 * valueNoise(vec2(along * 0.8 - time * 6.0, x * 4.0 + seed));
    c = engineColor * body * (1.2 + 2.2 * bulb) * veins
      + hot(engineColor, 0.6) * exp(-pow2(x * 6.0)) * pow(1.0 - t, 3.0) * 2.0;
  } else if (isType(TYPE_AFTERBURNER)) {
    // An afterburner: a short, wide, ragged flame, orange where it leaves the hot core.
    float turbulence = valueNoise(vec2(along * 0.9 - time * 35.0, x * 3.0 + seed));
    float width = mix(0.5, 0.95, t) * (0.85 + 0.3 * turbulence);
    float flame = exp(-(x * x) / (width * width)) * pow(max(1.0 - t, 0.0), 1.4);
    vec3 fire = mix(hot(engineColor, 0.7), vec3(1.6, 0.55, 0.12), smoothstep(0.1, 0.6, t));
    float core = exp(-(x * x) / 0.03) * pow(max(1.0 - t, 0.0), 3.0);
    c = fire * flame * (2.0 + 1.5 * turbulence) + vec3(1.0, 0.9, 0.8) * core * 3.0;
  } else if (isType(TYPE_PULSE)) {
    // A pulse drive: bright rings fired back down a faint column, a few a second.
    float column = exp(-(x * x) / 0.12) * pow(max(1.0 - t, 0.0), 2.0);
    float rings = pow(max(0.0, sin(along * 0.5 - time * 18.0 + seed)), 12.0)
                * exp(-pow2((abs(x) - mix(0.2, 0.6, t)) * 6.0)) * pow(max(1.0 - t, 0.0), 1.2);
    c = engineColor * column * 1.2 + hot(engineColor, 0.6) * rings * 3.0;
  } else {
    // Chemical (the default): a white-hot core that narrows away from the nozzle inside a softer
    // envelope, faint shock diamonds in the core and a little flicker.
    float flicker = 0.9 + 0.1 * noise(vec2(floor(time * 30.0) + seed, floor(t * 6.0)));
    float coreWidth = mix(0.32, 0.06, t);
    float core = exp(-(x * x) / (coreWidth * coreWidth)) * pow(max(1.0 - t, 0.0), 1.6);
    float envelopeWidth = mix(0.75, 0.35, t);
    float envelope = exp(-(x * x) / (envelopeWidth * envelopeWidth)) * pow(max(1.0 - t, 0.0), 2.4);
    float diamonds = 1.0 + 0.35 * max(0.0, sin(t * 28.0 - time * 3.0)) * step(t, 0.6);
    c = (engineColor * envelope * 2.5 + mix(engineColor, vec3(1.0), 0.65) * core * diamonds * 4.0) * flicker;
  }

  c *= 0.25 + 0.75 * throttle;
  outColor = vec4(applyFogLight(c, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
