#include fragment
#include math
#include lattice_noise
#include drive_gas
#include air_burn
#include draw_block

/* -- A drive's trail -----------------------------------------------------------------
   The gas a ship leaves along the way it flew under its travel drive (DriveTraceSystem),
   added to the picture on the quad of vertex/billboard/drive_path.glsl, one straight
   stretch of the trail each: billowing smoke, a few times as long as wide, and in it, while
   it is fresh, a handful of broad, soft strands winding slowly round each other. Nothing holds
   it in empty space: every part flies straight out from the trail at the speed it was
   given, so the whole pattern widens in proportion to its age, thins, breaks up and
   cools through the colours of `driveGas`.

   There is no marching: a thread is a line with a soft round profile, so where a pixel's
   ray passes nearest it and how much of its light the ray gathers there are worked out
   exactly (from outside, from within the trail and down its length alike). A thread too
   thin for a pixel is drawn a pixel wide and as much dimmer; whatever varies along the
   trail faster than a pixel shows, or than the eye flies past it in a frame, gives way
   to its mean, so nothing shimmers: to a ship riding along, its threads are straight
   streams of light.

   Through a planet's air (AirBurnSystem) the ship leaves a streak of glowing air down the trail's middle as a meteor
   does: straight and thin, cooling and widening back from the ship.

   Worked in the trail's own frame (xy across, z along), in the ship's radii.

   mWorld       translation the stretch's point nearest the eye, x, y, z axes its frame
   drawUser[0]: x its reach back and y on from there, z the gas's reach across, w its strength
   drawUser[1]: its age at its back end x and its far end y (0 fresh .. 1 gone); how far from its
                back end z and its far end w the trail itself ends (radii past the stretch; it
                fades in there)
   drawUser[2]: how far along the trail that point is, x in whole `PERIOD`s, y the rest (radii);
                z the ship's radius, w a whole number of the trail's own
   drawUser[3]: the planes it meets its neighbours in: how far they lean, back xy and far zw
   drawUser[4]: x radii along it the eye passes in a frame, y seconds (wrapped), z what it is made
                of (`driveGas`), w how far out its newest end the threads have not opened yet (radii)
   drawUser[5]: the dust round it (0..1): x at its back end, y in its middle, z at its far end;
                w how hot the air is its ship burns (K; 0: none)
   drawUser[6]: x how far back from its newest end that glows (radii)
----------------------------------------------------------------------------- */

#define reachBack (drawUser[0].x)
#define reachOn (drawUser[0].y)
#define strength (drawUser[0].w)
#define pathSeed (int(drawUser[2].w))
#define shipRadius (drawUser[2].z)
#define smear (drawUser[4].x)
#define seconds (drawUser[4].y)
#define kind (drawUser[4].z)

// The length after which the pattern's numbers start over (radii): a whole number of every wave and
// noise cell along the trail, so a float holds a place on a trail of any length.
#define PERIOD 5040.0
// Its threads, and how far they and the haze round them lie from its axis, fresh (radii).
#define THREADS 5
#define THREAD_OUT 1.0
#define HAZE 1.35
#define HAZE_SAMPLES 3
// How many times wider it is at the end of its life.
#define SPREAD 3.5
// Light too faint to see.
const float LEAST_LIGHT = 0.0008;
// What the dust's grains send on of the light.
const vec3 DUST = vec3(0.62, 0.60, 0.57);

// What is left of a wave `wavelength` long where the picture blurs `blur` of the trail into one.
float shown(float wavelength, float blur) { return 1.0 - smoothstep(0.2, 0.6, blur / wavelength); }

// Smooth noise along the trail in cells of `cell` radii (a divisor of PERIOD), a line for each `row`.
float along1(float s, float cell, int row, uint salt) {
  float x = s / cell, c = floor(x), f = x - c;
  ivec3 at = ivec3(int(c) + int(drawUser[2].x) * int(PERIOD / cell), row, pathSeed);
  return mix(latticeValue(at, salt), latticeValue(at + ivec3(1, 0, 0), salt), f * f * (3.0 - 2.0 * f));
}

// Thread `i`'s middle at `s` (xy) and how it leans there (zw), before the trail has widened. `keep`: what
// is left of its three waves.
vec4 threadAt(float fi, float s, vec3 keep) {
  float h = fract(fi * 0.618034 + float(pathSeed) * 0.137);
  float turn = TAU * h, w = TAU / PERIOD;
  vec4 c = vec4(cos(turn), sin(turn), 0.0, 0.0) * THREAD_OUT * (0.25 + 0.75 * fract(h * 7.31));
  vec3 k = w * vec3(26.0 + 5.0 * floor(h * 6.0), 97.0 + 13.0 * floor(h * 7.0), 315.0 + 45.0 * floor(h * 5.0));
  vec3 size = vec3(0.42, 0.2, 0.07) * keep;
  vec3 a = s * k + turn * vec3(1.0, 3.0, 5.0), b = s * k * vec3(1.0, 1.0, 1.0) + turn * vec3(2.0, 5.0, 1.0) + 1.3;
  c.xy += vec2(dot(size, sin(a)), dot(size, cos(b)));
  c.zw += vec2(dot(size * k, cos(a)), -dot(size * k, sin(b)));
  return c;
}

void main() {
  vec3 centre = mWorld[3].xyz, X = mWorld[0].xyz, Y = mWorld[1].xyz, Z = mWorld[2].xyz;
  vec3 dir = normalize(pos - eye), from = (eye - centre) / shipRadius;
  vec3 O = vec3(dot(from, X), dot(from, Y), dot(from, Z));
  vec3 D = vec3(dot(dir, X), dot(dir, Y), dot(dir, Z));

  // The ray's part between the planes the stretch ends in.
  float back = reachBack / shipRadius, on = reachOn / shipRadius;
  float t0 = 0.0, t1 = 1e6;
  for (int i = 0; i < 2; i++) {
    float side = i == 0 ? 1.0 : -1.0;
    vec2 lean = i == 0 ? drawUser[3].xy : drawUser[3].zw;
    float at = side * (O.z - dot(lean, O.xy) + (i == 0 ? back : -on));
    float grows = side * (D.z - dot(lean, D.xy));
    if (abs(grows) < 1e-7) { if (at < 0.0) discard; }
    else if (grows > 0.0) t0 = max(t0, -at / grows);
    else t1 = min(t1, -at / grows);
  }
  if (t1 <= t0) discard;

  // Where it passes nearest the axis: what the trail is like there, all along the ray.
  float across2 = max(dot(D.xy, D.xy), 1e-6);
  float tc = clamp(-dot(O.xy, D.xy) / across2, t0, t1);
  vec3 P = O + D * tc;
  float share = clamp((P.z + back) / max(back + on, 1e-6), 0.0, 1.0);
  float age = mix(drawUser[1].x, drawUser[1].y, share);
  if (age >= 1.0) discard;
  // Just out of the ship the threads still lie close together.
  float toHead = max(on - P.z + drawUser[1].w, 0.0);
  float toStart = max(P.z + back + drawUser[1].z, 0.0);
  float wide = (1.0 + (SPREAD - 1.0) * age) * mix(0.45, 1.0, smoothstep(0.0, max(drawUser[4].w, 1e-3), toHead));
  float ends = smoothstep(0.0, 8.0 * wide, toStart) * smoothstep(0.0, 1.5, toHead);
  float fade = strength * ends * pow(1.0 - age, 1.5) / sqrt(wide);
  // The gas looked through: as far as the ray stays in it.
  float sine = sqrt(across2);
  float haze = HAZE * wide;
  float off2 = dot(P.xy, P.xy);
  float slant = max(sine, 0.04) / haze;
  float u0 = (t0 - tc) * slant, u1 = (t1 - tc) * slant;
  float inIt = erf1(u1) - erf1(u0);
  float through = 0.5 * inIt / slant;
  // An eye in the gas isn't blinded by what is right before it: it dims by how far off the gas along the ray
  // lies on average, which changes smoothly all round the eye.
  float mean = tc + (exp(-u0 * u0) - exp(-u1 * u1)) / (1.7725 * max(inIt, 1e-4) * slant);
  fade *= pow2(mean / (mean + 4.0));
  // A ray down the trail's length would gather the light of all of it in one point, where the trail runs off
  // out of sight: the trail fades toward there instead.
  fade *= smoothstep(0.02, 0.4, sine);
  float veil = exp(-off2 / (haze * haze)) * min(through, 3.5);
  float reach = exp(-pow2(max(sqrt(off2) - 2.0 * wide, 0.0) * 4.0 / wide));
  if (fade * max(veil * 0.6, reach * 2.0) < LEAST_LIGHT) discard;

  // A pixel there, across the trail and along it (radii), and what the eye's own speed blurs.
  float pixel = max(length(fwidth(dir)) * 0.7 * tc, 1e-5);
  float blur = max(pixel / max(sine, 0.02), smear);
  vec3 keep = vec3(shown(PERIOD / 41.0, blur), shown(PERIOD / 160.0, blur), shown(PERIOD / 495.0, blur));
  float S = drawUser[2].y + P.z;
  float heat = driveHeat(age);
  // Riding along, what is seen of the gas is what flows back past the ship.
  float stream = 1.0 - shown(30.0, smear);

  vec3 light = vec3(0.0);
  float hot = 0.0;
  for (int i = 0; i < THREADS; i++) {
    float fi = float(i);
    float own = fract(fi * 0.618034 + float(pathSeed) * 0.291);
    float w = mix(0.22, 0.55, own) * wide * (1.0 + 2.0 * age);
    // It winds about a line along the trail: a ray that passes that line too far off never meets its glow.
    vec2 line = threadAt(fi, 0.0, vec3(0.0)).xy * wide;
    float clear = abs(D.x * (O.y - line.y) - D.y * (O.x - line.x)) / max(sine, 1e-3);
    if (sine > 0.05 && clear > wide + 9.0 * max(w, 0.8 * pixel)) continue;
    // Where the ray passes nearest it: the thread is all but straight there, so a few steps find it.
    float t = tc;
    vec2 gap = vec2(0.0);
    float pace = 1.0;
    for (int j = 0; j < 2; j++) {
      vec4 c = threadAt(fi, S + D.z * (t - tc), keep) * wide;
      gap = O.xy + D.xy * t - c.xy;
      vec2 v = D.xy - c.zw * D.z;
      pace = max(dot(v, v), 2.5e-3);
      float dt = clamp(-dot(gap, v) / pace, t0 - t, t1 - t);
      gap += v * dt;
      t += dt;
    }
    pace = sqrt(pace);
    // Never thinner than a pixel, and then as much dimmer.
    float shownW = max(w, 0.8 * pixel);
    float d2 = dot(gap, gap) / (shownW * shownW);
    if (d2 > 80.0) continue;
    float s = S + D.z * (t - tc);
    // Its light in clumps, more broken up the older it is.
    float broad = mix(0.5, along1(s, 63.0, i, 0x51c7u), shown(63.0, blur));
    float fine = mix(0.5, along1(s, 7.0, i, 0x2f5bu), shown(7.0, blur));
    float world = smoothstep(0.1 + 0.45 * age, 0.75 + 0.25 * age, 0.65 * broad + 0.35 * fine);
    float flow = mix(1.0, 0.55 + 0.9 * valueNoise1(toHead * 0.16 - seconds * (3.0 + 2.0 * own), i, 0x3a91u), stream);
    float bright = (0.25 + 0.75 * own) * mix(world, 0.6, stream) * flow;
    float gathered = 0.5 * (erf1((t1 - t) * pace / shownW) - erf1((t0 - t) * pace / shownW));
    float a = bright * gathered * min(1.0 / pace, 1.5) * w / shownW;
    // Soft all through, brightest along its middle.
    light += driveGas(heat, driveKind(kind, own)) * (a * (0.20 * exp(-d2) + 0.10 * exp(-d2 * 0.25)));
    hot += pow2(a * exp(-d2 * 1.5));
  }

  // The smoke: billows that widen with it, each size curled by the one above it, their detail given up where
  // it is too fine to see.
  ivec3 base = ivec3(int(drawUser[2].x), pathSeed, 0);
  float k1 = shown(9.0, blur) * shown(0.7, pixel / wide), k2 = shown(4.0, blur) * shown(0.35, pixel / wide);
  float k3 = shown(1.5, blur) * shown(0.15, pixel / wide);
  float torn = 0.0, hue = 0.0;
  for (int i = 0; i < HAZE_SAMPLES; i++) {
    // One sample in each third of the light its round profile gives.
    float t = clamp(tc + (float(i) - 1.0) * 0.62 * haze / max(sine, 0.04), t0, t1);
    vec3 at = O + D * t;
    vec2 q = at.xy / wide;
    float z = drawUser[2].y + at.z, billow = 0.5;
    float a1 = 0.0, a2 = 0.0;
    if (k1 > 0.0) a1 = k1 * (smoothValueNoise3(base * int(PERIOD / 9.0), vec3(z / 9.0, q * 0.9), 0x5a17u) - 0.5);
    if (k2 > 0.0) a2 = k2 * (smoothValueNoise3(base * int(PERIOD / 4.0), vec3(z / 4.0 + a1, q * 1.9 + a1 * 1.4), 0x2e91u) - 0.5);
    billow += 0.62 * a1 + 0.42 * a2;
    if (k3 > 0.0) billow += 0.2 * k3 * (smoothValueNoise3(base * int(PERIOD / 1.5), vec3(z / 1.5 + a2, q * 3.4 + a2), 0x61d3u) - 0.5);
    // Its colours drift from one to another along it and across.
    hue += k1 > 0.0 ? mix(0.5, smoothValueNoise3(base * int(PERIOD / 40.0), vec3(z / 40.0, q * 0.7), 0x7c3bu), k1) : 0.5;
    torn += smoothstep(0.24 + 0.1 * age, 0.86, billow);
  }
  torn /= float(HAZE_SAMPLES);
  float mist = veil * mix(0.16 + 2.4 * torn * torn, 0.65, stream);

  // The dust it runs through takes up its light.
  float dust = share < 0.5 ? mix(drawUser[5].x, drawUser[5].y, share * 2.0)
                           : mix(drawUser[5].y, drawUser[5].z, share * 2.0 - 1.0);
  // Threads only while it is fresh: soon it is just gas adrift.
  float drawn = 0.25 + 0.75 * exp(-age * 9.0);
  vec3 c = light * (0.8 * drawn) + driveGas(heat, driveKind(kind, hue / float(HAZE_SAMPLES))) * (mist * 1.1)
         + driveGas(min(heat + 0.3, 1.0), kind) * (hot * 0.25 * drawn);
  float airBack = toHead / max(drawUser[6].x, 1e-3);
  if (drawUser[5].w > 0.0 && airBack < 1.0) {
    // Its light gathered along the ray, no thinner than a pixel.
    float w = 0.25 + 0.75 * sqrt(airBack), shownW = max(w, 0.8 * pixel);
    float core = exp(-off2 / (shownW * shownW)) * min(w / max(sine, 0.1), 2.5) * w / shownW;
    float tears = mix(1.0, 0.35 + 1.3 * torn, smoothstep(0.1, 0.7, airBack));
    c += airWake(drawUser[5].w * (1.0 - 0.7 * airBack)) * airShown(drawUser[5].w)
       * (core * tears * exp(-2.0 * airBack) * (1.0 - smoothstep(0.6, 1.0, airBack)) * 0.6);
  }
  c *= mix(vec3(1.0), DUST * 3.0, clamp(dust, 0.0, 1.0));
  outColor = vec4(c * fade, 0.0);
  gl_FragDepth = sceneDepthAt(-(mView * vec4(dir * (tc * shipRadius), 0.0)).z);
}
