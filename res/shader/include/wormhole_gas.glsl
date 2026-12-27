#ifndef include_wormhole_gas
#define include_wormhole_gas

/* -- The gas round a wormhole that a ship holds open -----------------------------
   A ship that opens its own wormhole has no ring to hold it: it bends space ahead of its bow
   with its drive's field, and the thin gas the field gathers glows as it does round a
   ship under its travel drive (include/drive_gas). Worked in the opening's frame, in its
   radii: xy in its plane, +z out of it, toward the ship.

   - gathering: gas streams off the hull to one point and hangs there in a churning knot;
   - open: a thick, torn rim, brightest where it meets the opening, thinning outward into
     slowly turning billows, and the streams that still tie it to the ship;
   - let go: nothing holds it any more. The rim draws in, glows up once more, and what is
     left drifts apart as a torn ring that cools through the gas's colours.

   One nobody made has no ship to tie it, and its light is blue and white. Where it is stable the rim has come to rest:
   narrower, softer and more even. Where it isn't, the rim comes apart and its gas breaks outward.

   Smoke all through: broad billows curled by one another, never threads.

   Its values ride in the draw block's free slots (`OwnWormholeSystem`):
   drawUser[0]: xyz the opening's middle (camera-relative), w its radius (world units)
   drawUser[1]: xyz its z axis, w seconds (wrapped)
   drawUser[2]: xyz its x axis, w its seed
   drawUser[3]: x how far the gas has gathered (0..1), y how wide it stands open (0..1),
                z how far it is let go of (0..1), w how old what is left is (0..1)
   drawUser[4]: x how far off the ship's bow is, y how wide its hull is (radii of the opening),
                z what the gas is made of, w how strong the streams to the ship are
   drawUser[5]: x how far round it space is bent (radii), y the most steps, z a pixel's angle,
                w 1 where the picture itself is bent, 0 the sky alone
   drawUser[6]: x the light of the last glow, y how wide the ring that is left is (radii),
                zw light/wormhole_opening's
   The normal matrix's first column, which nothing here has another use for: x light/wormhole_gas's, y how far the
   rim has come to rest (0..1), z how far it is coming apart (0..1), w how far its light is blue and white (0..1)

   Usage: #include wormhole_gas (after `fogNoise`, gen/fog_noise)
     gasReach(p)          how far `p` is from any gas at least (radii; <= 0 in it)
     mouthEdge(q)         how far `q`, in the opening's plane (1 its edge), is outside its torn edge (0..1)
     gasAt(p, foot)       its light (rgb) and its density (a) at `p`; `foot` a pixel's width there
     marchGas(o, d, t1, jitter)  the light along the ray and what it leaves of what lies behind it (a)
----------------------------------------------------------------------------- */

#include math
#include drive_gas
#include draw_block

#define whSeconds (drawUser[1].w)
#define whSeed (drawUser[2].w)
#define whGather (drawUser[3].x)
#define whOpen (drawUser[3].y)
#define whLoose (drawUser[3].z)
#define whOld (drawUser[3].w)
#define whBow (drawUser[4].x)
#define whHull (drawUser[4].y)
#define whKind (drawUser[4].z)
#define whStreams (drawUser[4].w)
#define whCalm (mWorldIT[0].y)
#define whFray (mWorldIT[0].z)
#define whPale (mWorldIT[0].w)

// How far the gas reaches out of the rim's middle, and out of a stream's.
const float kRimReach = 0.80;
const float kStreamReach = 0.34;
const float kGasFarthest = 3.2;

vec4 gasNoise(vec3 q, float foot) {
  return textureLod(fogNoise, q * 0.125, log2(max(foot * 16.0, 1.0)));
}

// The radius the rim's middle lies at: a point's while the gas gathers, the opening's edge, then the ring that is left.
float rimAt() {
  return mix(mix(0.05, 1.05, whOpen), drawUser[6].y, whLoose);
}

// How far the rim's gas reaches along and across: the knot is a ball, the ring thins as it ages.
float rimWide() {
  float held = 0.34 * (1.0 - 0.22 * whCalm + 0.15 * whFray);
  return mix(mix(0.16 + 0.30 * whGather, held, smoothstep(0.0, 0.5, whOpen)), 0.42 + 0.5 * whOld, whLoose);
}

// How far its last wisps reach: further where it breaks outward.
float rimReach() { return (kRimReach / 0.34) * rimWide() * (1.0 + 0.9 * whFray * (1.0 - whLoose)); }

// Where the streams to the ship lie, `s` of the way from the opening to its bow: they flare toward the rim.
float streamAt(float s) {
  float rim = rimAt(), hull = 0.8 * whHull, k = 1.0 - s;
  return hull + (rim - hull) * k * k;
}

float gasReach(vec3 p) {
  float rho = length(p.xy);
  // Its section is flat: the shortest way to it is along the axis.
  float rim = (length(vec2(rho - rimAt(), p.z * 1.7)) - rimReach()) / 1.7;
  if (whStreams <= 0.0) return rim;
  float s = clamp(p.z / max(whBow, 0.1), 0.0, 1.15);
  // The surface leans: the way straight out to it is shorter than the way across.
  float stream = 0.6 * (abs(rho - streamAt(min(s, 1.0))) - kStreamReach);
  stream = max(stream, max(-p.z - 0.1, p.z - 1.2 * whBow));
  return min(rim, stream);
}

// Its edge is no line: the tunnel shows through a hole torn in the gas, its rags reaching inward and never quite still.
float mouthEdge(vec2 q) {
  float r = length(q);
  if (r < 0.40) return 0.0;
  vec4 a = gasNoise(vec3(q * 1.7, 0.10 * whSeconds + whSeed * 2.3), 0.0);
  vec4 b = gasNoise(vec3(q * 5.0 + (a.xw - 0.5) * 3.0, 0.22 * whSeconds + whSeed), 0.0);
  float edge = 1.03 - (0.17 * smoothstep(0.30, 0.72, a.x) + 0.15 * b.x) * (1.0 - 0.45 * whCalm + 0.45 * whFray);
  return max(smoothstep(edge - 0.13, edge + 0.03, r), smoothstep(0.92, 0.985, r));
}

vec4 gasAt(vec3 p, float foot) {
  float rho = max(length(p.xy), 1e-3);
  vec2 n = p.xy / rho;
  // Thick here and thin there, slowly changing places.
  float lumps = gasNoise(vec3(n * 1.0, whSeed * 0.31 + 0.012 * whSeconds), 0.0).x;
  float thick = smoothstep(0.32, 0.66, lumps);
  float rim = rimAt(), wide = rimWide() * mix(0.60 + 0.15 * whCalm, 1.75 - 0.35 * whCalm, thick);
  float off = rho - rim, out_ = max(off, 0.0);
  // Here and there the gas breaks outward, drawn out along its way.
  float bursts = whFray * smoothstep(0.1, 0.9, whOpen) * (1.0 - whLoose);
  float burst = bursts > 0.0 ? bursts * smoothstep(0.46, 0.68, gasNoise(vec3(n * 1.7, whSeed * 0.53
      + 0.03 * whSeconds), 0.0).w) : 0.0;
  float r = length(vec2(off - out_ + out_ / (1.0 + 2.4 * burst), p.z * 1.7)) / wide;

  // It turns slowly round the opening, the inner gas faster, and is drawn in as it turns.
  float turn = 0.05 * whSeconds + 0.55 * exp(-1.4 * max(off, 0.0)) + 0.35 * off;
  float cs = cos(turn), sn = sin(turn);
  vec3 q = vec3(p.x * cs - p.y * sn, p.x * sn + p.y * cs, p.z);
  q.xy *= 1.0 - 0.6 * burst * out_ / rho;
  vec3 flow = vec3(0.0, 0.0, 0.045 * whSeconds) + whSeed * vec3(0.37, 0.71, 0.53);
  vec4 broad = gasNoise(q * (1.55 - 0.25 * whCalm) + flow, foot * 1.6);
  vec4 fine = gasNoise(q * 3.6 + (broad.xyw - 0.5) * 2.6 + flow.zxy * 1.7, foot * 3.6);
  float smoke = mix(0.55 * broad.x + 0.45 * fine.z, 0.66 * broad.x + 0.34 * fine.x, 0.6 * whCalm);

  // The rim: whole at its middle, torn away outward.
  float shape = exp(-r * r * 0.9);
  float dens = smoothstep(0.66 - 0.34 * shape, 0.98 - 0.34 * shape, smoke + 0.10 * shape) * (0.25 + 0.75 * shape)
      * smoothstep(1.0, 0.7, length(vec2(off, p.z * 1.7)) / rimReach());
  // It frays as it is let go of: whole stretches of the ring go first.
  dens *= 1.0 - whLoose * smoothstep(0.42, 0.75, 1.0 - lumps + 0.30 * whOld - 0.10);
  dens *= 1.0 - whFray * (1.0 - whLoose) * (1.0 - thick) * (1.0 - burst) * smoothstep(0.32, 0.52, broad.w);
  dens *= 1.0 - whLoose * (0.25 + 0.75 * whOld * (2.0 - whOld));
  // The opening itself stays clear.
  float clearIn = whOpen * (1.0 - whLoose);
  dens *= mix(1.0, smoothstep(-0.46, -0.10, off + 0.24 * (broad.w - 0.5)), clearIn * smoothstep(0.05, 0.35, whOpen));

  // How hot it is: struck at the edge, cooling outward; what is left cools as a trail does.
  float edge = exp(-pow2(off / 0.16)) * exp(-pow2(p.z / 0.22));
  float held = mix(0.34 + 0.24 * exp(-r * 1.3), 0.70, clearIn * edge);
  held = mix(0.46 + 0.30 * exp(-r * r * 2.5) * whGather, held, smoothstep(0.0, 0.3, whOpen));
  float heat = mix(held, 0.62 * exp(-2.6 * whOld), whLoose);
  heat = clamp(heat + 0.22 * (fine.x - 0.5) + 0.6 * drawUser[6].x, 0.0, 1.0);
  vec3 c = driveGas(heat, driveKind(whKind, broad.w)) * (0.30 + 1.1 * fine.y * fine.y + 0.55 * clearIn * edge * fine.z);
  // Blue where it is thin, near white where it is hot.
  vec3 pale = mix(vec3(0.22, 0.52, 1.50), vec3(0.58, 0.86, 1.42), smoothstep(0.35, 0.85, heat + 0.4 * (fine.y - 0.5)));
  c = mix(c, pale * (1.3 * dot(c, vec3(0.30, 0.45, 0.25))), whPale);
  // The tunnel's light on the folds that face it.
  c += vec3(0.16, 0.24, 0.62) * (clearIn * exp(-2.6 * abs(off)) * (0.3 + 0.7 * fine.z));

  vec4 sum = vec4(c, 1.0) * dens;

  // The streams that tie it to the ship.
  if (whStreams > 0.0 && p.z > -0.05 && p.z < 1.2 * whBow) {
    float s = clamp(p.z / max(whBow, 0.1), 0.0, 1.0);
    float across = (rho - streamAt(s)) / (0.10 + 0.13 * (1.0 - s));
    if (abs(across) < 2.6) {
      float wind = 0.8 * s + 0.03 * whSeconds;
      float cw = cos(wind), sw = sin(wind);
      vec2 m = vec2(n.x * cw - n.y * sw, n.x * sw + n.y * cw);
      // A few broad ones, their gas on its way to the rim.
      float lobe = smoothstep(0.40, 0.62, gasNoise(vec3(m * 1.5, whSeed * 0.7 + 0.2 * s), foot * 2.0).x);
      vec4 a = gasNoise(vec3(m * 2.1, (1.0 - s) * whBow * 1.1 - 0.30 * whSeconds) + whSeed * 0.19, foot * 2.6);
      vec4 b = gasNoise(vec3(m * 4.6, (1.0 - s) * whBow * 2.0 - 0.52 * whSeconds) + (a.xyw - 0.5) * 1.8, foot * 5.0);
      float body = smoothstep(0.30, 0.74, 0.6 * a.x + 0.4 * b.z);
      float ends = smoothstep(1.12, 0.80, p.z / max(whBow, 0.1)) * smoothstep(-0.05, 0.12, p.z);
      float d = whStreams * lobe * body * exp(-across * across) * ends * 0.55;
      sum += vec4(driveGas(0.42 + 0.22 * (1.0 - s), driveKind(whKind, a.w)) * (0.5 + 1.1 * b.y * b.y), 1.0) * d;
    }
  }
  sum.rgb /= max(sum.a, 1e-4);
  sum.a *= smoothstep(0.0, 0.12, whGather);
  return sum;
}

// The optical depth of a radius of its densest gas, and how strongly it glows.
const float kGasThick = 3.4;
const float kGasGlow = 0.95;

vec4 marchGas(vec3 o, vec3 d, float t1, float jitter) {
  // The part of the ray near it at all.
  float b = dot(o, d), far2 = pow2(kGasFarthest + (whStreams > 0.0 ? whBow : 0.0));
  float h = b * b - dot(o, o) + far2;
  if (h <= 0.0) return vec4(0.0, 0.0, 0.0, 1.0);
  h = sqrt(h);
  float t = max(-b - h, 0.0), end = min(-b + h, t1);
  int steps = int(drawUser[5].y);
  float least = 2.9 / float(steps);
  vec3 light = vec3(0.0);
  float left = 1.0;
  t += jitter * least;
  int most = min(steps * 2, 96);
  for (int i = 0; i < 96; i++) {
    if (i >= most || t >= end || left < 0.02) break;
    vec3 p = o + d * t;
    // Past all of it, on the way out.
    if (d.z < 0.0 ? p.z < -1.3 : p.z > max(1.2 * whBow, 1.3)) break;
    // One that runs along a stream would use up its steps before what lies beyond: the later ones grow, to the end.
    float far = (end - t) / float(most - i) * smoothstep(0.55, 0.95, float(i) / float(most));
    // The streams are smoother than the rim.
    float stride = least * mix(1.0, 2.2, smoothstep(0.7, 2.0, p.z));
    float away = gasReach(p);
    if (away > 0.0) {
      // On to where there may be some, its first step inside jittered as the ray's own start is.
      t += max(away, max(0.4 * stride, far));
      continue;
    }
    float dt = min(max(stride, far), end - t + 1e-4);
    vec4 g = gasAt(p, drawUser[5].z * t);
    if (g.a > 0.002) {
      float a = 1.0 - exp(-g.a * kGasThick * dt);
      // What is right before the eye dims.
      a *= smoothstep(0.0, 0.25, t);
      light += left * a * g.rgb * kGasGlow;
      // Pale gas would be lost before a bright planet: it hides more of what lies behind it.
      left *= 1.0 - a * mix(mix(0.75, 0.97, whPale), 0.45, whLoose);
    }
    t += dt;
  }
  return vec4(light, left);
}

#endif
