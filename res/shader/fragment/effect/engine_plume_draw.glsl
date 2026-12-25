#include fragment
#include math
#include lattice_noise
#include dither
#include glow_capsule
#include gas_column
#include thermal_glow

// An engine's exhaust in empty space as a glowing volume, one quad cut to its outline
// (vertex/billboard/plume packs it): the light of the gas along each pixel's ray, so the plume looks
// round from every side and deep when looked down from behind. With no air to hold it in, the gas flies
// straight on from the nozzle at the speed it left with: its jet widens evenly, what varies in it (a
// streak, a pulse) keeps its place across the jet and runs down it at one speed, and it thins with the
// square of its width. There is nothing for shocks to stand against, so none do. What it shines like is
// the drive type's (`Enums.PlumeType`). Drawn additively, at the depth its light comes from.

flat in vec4 vNozzle;
flat in vec4 vBack;
flat in vec4 vLook;
flat in vec4 vColor;
flat in vec3 vAcross;
flat in float vRoot;
flat in float vBoost;
in float vFog;

#define plumeType (vNozzle.w)
#define seed (vLook.y)
#define brightness (vLook.z)
#define samples (vLook.w)
#define engineColor (vColor.rgb)
#define pixelWidth (vColor.a)
#define root (vRoot)
#define time shaderTime

#define TYPE_ION 1.0
#define TYPE_FUSION 2.0
#define TYPE_BIO 3.0
#define TYPE_AFTERBURNER 4.0
#define TYPE_PULSE 5.0
#define MAX_SAMPLES 10
// The ceiling a plume's brightest channel eases towards: under what the scene's tone curve clips, so
// its core keeps its colour and stays below a star's disc.
#define PEAK 1.15
// The gas's light per nozzle width of path, against the strengths below.
#define GAIN 4.0

bool isType(float k) { return abs(plumeType - k) < 0.5; }

// Gas spread as a gaussian of width `s` (in the jet's own width) at `u2`, the squared place across it.
// Never thinner than a pixel: a thinner one is widened and dimmed to the same light, so far plumes
// don't crawl.
float spread(float u2, float s, float pixel) {
  float v2 = s * s + 0.36 * pixel * pixel;
  return exp(-u2 / v2) * s * s / v2;
}

// The light the gas gives at a point, per nozzle width of path: `u` its place across the jet (1 its
// side), `t` 0 at the nozzle to 1 at the tip, `w` the jet's width there in nozzle widths, `along` the
// distance from the nozzle in them, `fine` how far fine structure shows at the plume's size on screen.
vec3 gasLight(vec2 u, float t, float w, float along, float fine) {
  float u2 = dot(u, u);
  float r = sqrt(u2);
  float thin = 1.0 / (w * w);
  float pixel = pixelWidth / (root * w);
  // Cooler all the way out, so it shines less.
  float ends = pow(max(1.0 - t, 0.0), 1.8);
  float turn = atan(u.y, u.x) / TAU;
  int row = int(seed * 13.0);
  vec3 c;
  if (isType(TYPE_ION)) {
    // Ions from a grid, all at one speed: a clean, steady, nearly parallel beam with a flat front, glowing
    // in its own colour only, and a thin mist of slow ions round where it leaves.
    float beam = (1.0 - smoothstep(0.45, 0.95, r)) * mix(1.0, 0.8 + 0.4 * cos(r * 26.0), fine * exp(-along * 0.5));
    float heart = spread(u2, 0.22, pixel);
    float mist = exp(-u2 * 1.6) * exp(-along * 1.1);
    c = engineColor * (beam * 0.32 + mist * 0.7)
      + glowHot(engineColor, 0.45) * heart * (0.7 + 1.6 * exp(-along * 0.12));
  } else if (isType(TYPE_FUSION)) {
    // Plasma let out of a magnetic nozzle: a blinding thread down its middle, and round it a sheath
    // drawn out along the field's lines, which open like a flower.
    float heart = spread(u2, 0.14, pixel);
    float lines = 0.5 + 0.5 * cos(TAU * 9.0 * turn + seed);
    lines = mix(0.45, lines * lines, fine);
    float sheath = exp(-pow2((r - 0.62) * 5.5)) * lines;
    float glow = spread(u2, 0.45, pixel);
    float surge = 0.9 + 0.2 * valueNoise1(along * 0.35 - time * 16.0, row, 29u);
    c = glowHot(engineColor, 0.55) * heart * 4.0 * surge * pow(w, 0.35) + engineColor * (sheath * 0.9 + glow * 0.4);
  } else if (isType(TYPE_BIO)) {
    // Plasma spat out in gulps: soft clots that swell as they fly, joined by strands.
    float beat = along * 0.22 - time * 2.6 + seed;
    float clot = pow2(0.5 + 0.5 * sin(TAU * beat));
    float strands = valueNoise1(turn * 7.0 + 0.6 * sin(TAU * beat * 0.5), row + int(floor(beat)) * 5, 11u);
    float body = spread(u2, mix(0.3, 0.62, clot), pixel);
    c = engineColor * body * (0.35 + 1.5 * clot) * mix(1.0, 0.45 + 1.1 * strands, fine)
      + glowHot(engineColor, 0.4) * spread(u2, 0.2, pixel) * (0.5 + 2.0 * exp(-along * 0.4));
  } else if (isType(TYPE_AFTERBURNER)) {
    // Fuel poured in past what burns: thick gas full of soot, white-hot where it leaves and glowing
    // yellow, orange and red as it opens and cools, torn into streaks by how unevenly it burns.
    int lane = int(floor((turn + 0.5) * 14.0));
    float across = fract((turn + 0.5) * 14.0);
    float gust = mix(valueNoise1(along * 0.4 - time * 13.0, lane + row, 13u),
                     valueNoise1(along * 0.4 - time * 13.0, (lane + 1) % 14 + row, 13u), smoothstep(0.0, 1.0, across));
    gust = mix(valueNoise1(along * 0.4 - time * 13.0, row + 40, 13u), gust, smoothstep(0.1, 0.5, r) * fine);
    float body = spread(u2, 0.34 + 0.3 * gust, pixel);
    float kelvin = 6200.0 * pow(w, -0.62) * (1.0 - 0.25 * r) * (0.86 + 0.28 * gust);
    c = thermalGlow(kelvin) * body * (0.4 + 1.3 * gust) * 1.5 * sqrt(w)
      + glowHot(engineColor, 0.5) * spread(u2, 0.22, pixel) * exp(-along * 0.35) * 2.4;
  } else if (isType(TYPE_PULSE)) {
    // Charges let off one after another: each a hollow shell of plasma that flies off and opens.
    float beat = along * 0.13 - time * 2.4 + seed;
    float since = fract(beat);
    float shell = exp(-pow2((since - 0.5 + 0.16 * u2) * 8.0));
    float rim = exp(-pow2((r - 0.55) * 4.0));
    c = engineColor * spread(u2, 0.35, pixel) * 0.25
      + glowHot(engineColor, 0.5) * spread(u2, 0.3, pixel) * exp(-along * 0.5) * 1.6
      + mix(engineColor, glowHot(engineColor, 0.4), rim) * shell * (0.25 + 1.5 * rim) * 1.3 * sqrt(w);
  } else {
    // Chemical (the default): burnt gas, white-hot at the nozzle, clear and in the engine's colour a
    // little way out, in faint streaks that open with the jet.
    float heart = spread(u2, 0.24, pixel);
    float fan = spread(u2, 0.52, pixel);
    float lanes = turn * 18.0;
    int lane = int(floor(lanes)) + 9;
    float streak = mix(latticeValue(ivec3(lane, row, 0), 17u), latticeValue(ivec3((lane + 1) % 18, row, 0), 17u),
                       smoothstep(0.0, 1.0, fract(lanes)));
    streak = mix(1.0, 0.45 + 1.1 * streak, smoothstep(0.12, 0.5, r) * fine);
    float surge = 0.85 + 0.3 * valueNoise1(along * 0.3 - time * 15.0, row, 19u);
    c = engineColor * fan * streak * surge * 0.85 * pow(w, 0.3)
      + glowHot(engineColor, 0.6) * heart * exp(-along * 0.11) * 3.4;
  }
  // Boosted, more fuel burns hotter: a white-hot core that reaches far down the jet.
  c += glowHot(engineColor, 0.8) * spread(u2, 0.26, pixel) * (vBoost * 2.2 * pow(w, 0.6));
  // The gas fades out before the quad's edge and its tip, so neither ever shows.
  return c * (thin * ends * (1.0 - smoothstep(0.75, 1.0, r)));
}

void main() {
  vec3 d = normalize(pos - eye);
  vec3 a = vNozzle.xyz;
  vec3 back = vBack.xyz;
  float len = vBack.w, width = vLook.x, nozzle = width * root;

  float n = clamp(samples, 2.0, float(MAX_SAMPLES));
  GasRay ray;
  if (!gasRay(a, back, len, nozzle, width, d, n, ray)) discard;

  float jitter = ditherAt(gl_FragCoord.xy);
  float fine = 1.0 - smoothstep(0.03, 0.12, pixelWidth);
  vec3 across = vAcross, up = cross(back, across);

  vec3 light = vec3(0.0);
  float sum = 0.0, depth = 0.0;
  for (int i = 0; i < MAX_SAMPLES; i++) {
    if (float(i) >= n) break;
    float ds;
    float s = gasSample(ray, float(i) + jitter, ds);
    vec3 p = d * s - a;
    float along = dot(p, back);
    float t = along / len;
    float w = mix(1.0, 1.0 / root, t);
    vec3 g = gasLight(vec2(dot(p, across), dot(p, up)) / (nozzle * w), t, w, along / nozzle, fine) * (ds / nozzle);
    float weight = g.x + g.y + g.z + 1e-9;
    light += g;
    sum += weight;
    depth += weight * s;
  }
  light *= GAIN;
  // Looking down the plume gathers its whole length: its brightest channel eases towards a ceiling, the
  // others with it, so a plume seen end on is a hot centre fading out through its colour rather than a
  // disc burnt white.
  light *= 1.0 / (1.0 + max3(light.x, light.y, light.z) / PEAK);
  light *= brightness;
  outColor = vec4(light * vFog, 0.0);
  float where = -(mView * vec4(d * (depth / sum), 0.0)).z;
  gl_FragDepth = sceneDepthAt(where);
}
