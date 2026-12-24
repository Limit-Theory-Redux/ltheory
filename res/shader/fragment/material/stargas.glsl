#include fragment
#include math
#include noise
#include planet_detail
#include star_surface
#include star_gas
#include draw_block

// The gas round a special star, drawn on a shell `halo` of its radii round it, seen from outside or inside
// (`StarLook`, `PlanetMaterials.starGas`). Its shape is baked once (include/star_gas) and marched here; what
// moves is worked out as it is drawn:
// - a pulsar's remnant: round the star the ring where its wind stops, wisps leaving it outward, and two thin
//   jets, brighter where they come toward the eye; the star itself flashing as its beams sweep past;
// - a Wolf-Rayet star's blown-off clumps, brightening as its wind's gusts run out through them;
// - a young star's cloud lit from within, its light wandering as gas falls on it; the thin disc it feeds,
//   turning, with the gaps its planets sweep; its jets' knots flying out;
// - a magnetar's ring of dust, and the light of its flares running out through it.
// Drawn with alpha blending (its light over how much it hides).

#define origin (mWorld[3].xyz)  // camera-relative position of the star
#define rStar (drawScale.x)     // the star's radius
#define time (drawUser[0].x)
#define quality (drawUser[0].y) // 0..1, how finely it is marched

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;       // its black body's colour (linear, brightest channel 1)
  float kind;       // which gas (GAS_REMNANT ..)
  float halo;       // the shell's radius / the star's radius
  float seed;       // 0..1
  float spin;       // a pulsar's turns a second
  float tilt;       // 0..1 how far its beams lean from its axis
  float beams;      // 0..1 its jets' and flashes' brightness
  float flares;     // 0..1 how often and how bright it bursts
  float amount;     // 0..1 how much gas there is
  float disc;       // 0..1 a young star's disc
  float bakedAt;    // when its volume was done: it fades in from there
};
uniform sampler3D gasVolume;  // gen/star_gas
uniform sampler3D fogNoise;   // gen/fog_noise: r smooth, g ridged, b billows, a smooth, tiling every 8 cells

const float kRing = 0.12;      // where a pulsar's wind stops, reaches
const int kParts = 10;          // the pieces of a ray through the gas its steps are shared out over
const float kDiscReach = 0.24; // a young star's disc's radius, reaches

// The noise volume at `p` (its cells), read as coarsely as a pixel `foot` there needs: each about -0.5..0.5.
vec4 gasNoise(vec3 p, float foot) {
  return textureLod(fogNoise, p / 8.0, max(log2(foot * 16.0 + 1e-5), 0.0)) - vec4(0.5, 0.45, 0.5, 0.5);
}

float dither(vec2 p) { return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715)))); }

vec2 ballHit(vec3 o, vec3 d, float r) {
  float b = dot(o, d), q = b * b - dot(o, o) + r * r;
  if (q < 0.0) return vec2(1.0, -1.0);
  q = sqrt(q);
  return vec2(max(-b - q, 0.0), -b + q);
}

// What a pulsar's wind lights round it: its ring and wisps in the plane across its axis, its two jets.
vec3 pulsarWind(vec3 o, vec3 d, float tEnd, float px, uint salt, float jitter) {
  vec3 ow = o / kRing;
  vec2 s = ballHit(ow, d, 4.2);
  s.y = min(s.y, tEnd / kRing);
  if (s.y <= s.x) return vec3(0.0);
  float near = -dot(ow, d);
  int steps = int(mix(24.0, 48.0, quality));
  vec3 sum = vec3(0.0), own = cellHash(vec3(1.0, 2.0, 3.0), salt) * 8.0;
  for (int i = 0; i < steps; ++i) {
    // Steps crowd round the star, where the ring and the jets are thin
    float v = 2.0 * (float(i) + jitter) / float(steps) - 1.0;
    float span = v < 0.0 ? max(near - s.x, 0.0) : max(s.y - near, 0.0);
    float t = clamp(near, s.x, s.y) + sign(v) * span * (0.35 * abs(v) + 0.65 * v * v);
    float dt = span * (0.35 + 1.3 * abs(v)) * 2.0 / float(steps);
    vec3 p = ow + d * t;
    float r = length(p.xz), ah = abs(p.y), foot = px * t;
    vec3 e = vec3(p.x, 0.0, p.z) / max(r, 1e-3);
    float g = 0.0, wisps = 0.0;
    float flat_ = exp(-sq(p.y / (0.07 + 0.13 * r)));
    if (flat_ > 0.01) {
      // Fibres laid round the axis at many radii, each part of the way round, none quite a circle, moving out
      vec4 bend = gasNoise(vec3(e.xz * 1.3, 0.1 * time) + own, foot);
      float rr = r * (1.0 + 0.30 * bend.r + 0.10 * bend.a) + 0.10 * p.y;
      vec4 a = gasNoise(vec3(e.xz * 0.8, rr * 1.5 - 0.16 * time) + own.yzx, foot);
      vec4 b = gasNoise(vec3(e.xz * 1.4, rr * 3.4 - 0.36 * time) + own.zxy, foot * 2.0);
      wisps = 0.05 + 1.3 * sq(smoothstep(0.08, 0.46, a.g)) + 0.9 * sq(smoothstep(0.12, 0.48, b.g));
      wisps *= 0.15 + 1.7 * smoothstep(-0.12, 0.25, a.a);
      g = flat_ * wisps * smoothstep(0.75, 1.0, rr) * exp(-sq(max(r - 1.0, 0.0) / 1.25)) * 1.5;
      float thin = max(0.035, 0.7 * foot);
      g += 3.0 * exp(-sq((rr - 1.0) / thin) - sq(p.y / 0.05)) * (0.035 / thin) * (0.35 + 1.8 * max(bend.a + 0.1, 0.0));
    }
    sum += dt * mix(vec3(0.50, 0.66, 1.0), vec3(0.95, 0.90, 0.85), 0.35 * min(wisps, 1.0)) * g
      * pow(1.0 / (1.0 + 0.5 * dot(e, d)), 3.0) * 11.0;
    // Two jets along its axis, kinked, their gas streaming out
    if (r < 0.9) {
      vec4 k = gasNoise(vec3(p.y * 0.9, 1.0, 0.0) + own, 0.0);
      vec2 c = p.xz - 0.22 * ah * vec2(k.r, k.a);
      float wide = max(0.03 + 0.055 * ah, 0.7 * foot);
      float along = exp(-dot(c, c) / (wide * wide)) * smoothstep(0.05, 0.4, ah) * smoothstep(4.0, 0.8, ah);
      if (along > 0.004) {
        float flow = 0.25 + 2.2 * sq(clamp(0.5 + 1.3 * gasNoise(vec3(c * 5.0, p.y * 1.8 - sign(p.y) * 0.7 * time) + own, foot * 3.0).r, 0.0, 1.0));
        sum += dt * vec3(0.62, 0.72, 1.0) * 40.0 * along * flow * ((0.03 + 0.055 * ah) / wide)
          * pow(1.0 / (1.0 + 0.5 * sign(p.y) * d.y), 2.6);
      }
    }
  }
  return sum * kRing * beams;
}

// How dense a young star's disc is at `p` (its axis y), `x` the radius over its reach.
float discDust(vec3 p, float x, float foot, uint salt) {
  float h = 0.075 * kDiscReach * pow(x, 1.25) + 0.0015;
  float e = exp(-0.5 * sq(p.y / h));
  if (e < 0.002) return 0.0;
  // Its gas in shearing arcs, turning faster inward
  float a = atan(p.z, p.x) + 1.9 * log(x + 0.02) - 0.05 * time / pow(x + 0.05, 1.5);
  vec3 own = cellHash(vec3(4.0, 2.0, 3.0), salt) * 8.0;
  vec4 n = gasNoise(vec3(vec2(cos(a), sin(a)) * 1.1, x * 7.0) + own, foot * 30.0);
  vec4 f = gasNoise(vec3(vec2(cos(a), sin(a)) * 2.3, x * 19.0) + own.zxy, foot * 80.0);
  float arcs = exp(4.5 * n.r + 4.0 * f.r);
  float gap = 1.0 - 0.985 * exp(-sq((x - 0.46) / 0.035)) - 0.94 * exp(-sq((x - 0.72) / 0.028));
  return 52.0 * disc * e * arcs * gap * smoothstep(1.12, 0.8, x) * smoothstep(0.03, 0.05, x) / (0.12 + x);
}

// How a young star's light, `toward` the cosine it turns by, is sent on by dust: mostly onward.
float scattered(float turn) {
  const float g = 0.5;
  return 0.25 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * turn, 1.5) + 0.08;
}

// A young star's disc along the ray: its light, and what it lets through (`through`); `at` its place.
vec3 youngDisc(vec3 o, vec3 d, float tEnd, float px, uint salt, vec3 star, float jitter, out vec3 through, out float at) {
  through = vec3(1.0);
  at = -1.0;
  float H = 0.26 * kDiscReach, R = 1.15 * kDiscReach;
  vec2 s = inBox(o, d, vec3(R, H, R));
  s.y = min(s.y, tEnd);
  if (s.y <= s.x || disc <= 0.0) return vec3(0.0);
  int steps = int(mix(20.0, 52.0, quality));
  float dt = (s.y - s.x) / float(steps);
  vec3 sum = vec3(0.0);
  const vec3 K = vec3(0.80, 1.0, 1.20);
  for (int i = 0; i < steps; ++i) {
    float t = s.x + (float(i) + jitter) * dt;
    vec3 p = o + d * t;
    float rc = length(p.xz), x = rc / kDiscReach;
    if (x > 1.14) continue;
    float k = discDust(p, x, px * t, salt);
    if (k <= 0.0) continue;
    if (at < 0.0) at = t;
    float r2 = dot(p, p);
    // Its own shade: the inner disc stands in the way of the light to its middle, not to its faces
    vec3 lit = star * exp(-k * rc * K * 0.16) * scattered(dot(p, d) / sqrt(max(r2, 1e-8))) * 0.38 / (0.0030 + r2);
    vec3 a = exp(-k * K * dt);
    sum += through * lit * (1.0 - a) * vec3(1.0, 0.86, 0.74);
    through *= a;
  }
  return sum;
}

// A young star's jets at `p`: ragged caps where their gas strikes what went before it, a thin beam between.
vec3 youngJets(vec3 p, float foot, uint salt) {
  float ay = abs(p.y), side = sign(p.y);
  if (dot(p.xz, p.xz) > 0.05 || ay < 0.03 || ay > 1.2) return vec3(0.0);
  vec3 own = cellHash(vec3(6.0, 2.0, 3.0), salt) * 8.0;
  vec4 k = gasNoise(vec3(p.y * 3.0, 1.0, 0.0) + own, 0.0);
  vec2 c = p.xz - 0.045 * vec2(k.r, k.a);
  float rc = length(c), glow_ = 0.0;
  for (int m = 0; m < 5; ++m) {
    float run = (float(m) + 0.3 * side + 0.05 * time + seed * 5.0) / 5.0, born = floor(run);
    run -= born;
    float y = 0.10 + 1.05 * run, back = y - ay;
    if (back < -0.05) continue;
    float wide = 0.020 + 0.085 * y;
    float cap = wide * sqrt(max(back + 0.004, 0.0) / 0.055);
    float skirt = exp(-sq((rc - cap) / (0.010 + 0.12 * cap))) * exp(-back / (0.030 + 0.09 * y)) * smoothstep(-0.004, 0.0, back);
    float head = exp(-sq(back / 0.018) - sq(rc / (0.55 * wide)));
    glow_ += (skirt * 0.45 + head * 1.6) * pow(cellHash(vec3(float(m), born, side), salt + 39u).x, 1.6) * 1.7
      * smoothstep(0.0, 0.1, run) * smoothstep(1.0, 0.75, run);
  }
  float wide = max(0.006 + 0.012 * ay, 0.7 * foot);
  float beam = exp(-sq(rc / wide)) * ((0.006 + 0.012 * ay) / wide) * smoothstep(1.0, 0.2, ay);
  if (glow_ + beam < 0.004) return vec3(0.0);
  vec4 n = gasNoise(vec3(c.x, (p.y - side * 0.011 * time) * 0.55, c.y) * 13.0 + own, foot * 13.0);
  float knots = 0.30 + 1.8 * sq(clamp(0.5 + 1.2 * gasNoise(vec3(c * 12.0, p.y * 8.0 - side * 0.35 * time) + own, foot * 12.0).r, 0.0, 1.0));
  vec3 tint = mix(vec3(1.0, 0.46, 0.38), vec3(0.75, 0.85, 1.0), exp(-ay * 5.0));
  return tint * glow_ * (0.25 + 3.2 * sq(max(n.g + 0.35, 0.0))) * 15.0
    + mix(tint, vec3(1.0, 0.8, 0.75), 0.5) * beam * knots * 16.0;
}

void main() {
  float pixelTurn = length(fwidth(normalize(pos - eye)));
  // One layer of the shell (it faces inward): from outside its far side, from within all of it.
  if (!gl_FrontFacing) discard;
  float shown = clamp((time - bakedAt) / 1.5, 0.0, 1.0);
  if (bakedAt <= 0.0 || shown <= 0.0) discard;

  // The gas's own axes, y the star's axis, leaning by its seed.
  uint salt = uint(seed * 65535.0);
  float lean = kind == GAS_RING ? 0.9 : 0.55;
  vec3 y = normalize(vec3(lean * sin(seed * 6.2832), 1.0, lean * cos(seed * 6.2832)));
  vec3 x = normalize(cross(y, vec3(0.0, 0.0, 1.0))), z = cross(x, y);
  // In reaches, from the star; the reach as large as fits the shell with its box.
  vec3 box = gasBox(kind);
  float reach = halo / 1.42;
  vec3 ro = (eye - origin) / (rStar * reach), rd = normalize(pos - eye);
  vec3 o = vec3(dot(ro, x), dot(ro, y), dot(ro, z)), d = vec3(dot(rd, x), dot(rd, y), dot(rd, z));

  // Where the ray meets the star, if it does: it hides what lies behind.
  float rs = 1.0 / reach, near = -dot(o, d);
  float miss = length(o + d * near);
  float tStar = miss < rs && near > 0.0 ? near - sqrt(rs * rs - miss * miss) : 1e9;
  float jitter = dither(gl_FragCoord.xy);

  // The star's light where its gas reaches the eye: a point once its disc is finer than a pixel, flashing as
  // a pulsar's beams sweep past.
  float burst = max(0.0, sin(time * 0.23 + seed * 40.0) * sin(time * 0.61 + seed * 13.0));
  float flare = flares * pow(burst, 6.0);
  vec3 star = color;
  float point = 0.0;
  if (near > 0.0) {
    float size = pixelTurn * near;
    float off = miss / max(size, 1e-9);
    point = exp(-off * off * 0.4) * (1.0 - smoothstep(0.7, 2.0, rs / size)) * 24.0;
    if (kind == GAS_REMNANT || kind == GAS_RING) {
      float phi = time * spin * 6.2832 + seed * 20.0, th = 0.4 + tilt * 0.9;
      vec3 beam = vec3(sin(th) * cos(phi), cos(th), sin(th) * sin(phi));
      point *= 0.55 + 1.6 * beams * pow(abs(dot(beam, d)), 24.0) + 4.0 * flare;
    }
  }
  float mood = 1.0;
  if (kind == GAS_CLOUD) mood = 1.0 + 0.30 * gradNoise(vec3(time * 0.35, 3.0, 0.0), salt + 50u)
    + 0.12 * gradNoise(vec3(time * 1.5, 7.0, 0.0), salt + 51u) + 1.2 * flare;

  vec3 col = vec3(0.0), through = vec3(1.0);

  // What stands in the middle, worked out apart and laid into the gas where the ray passes it.
  vec3 midLight = vec3(0.0), midThrough = vec3(1.0);
  float midAt = max(near, 0.0);
  if (kind == GAS_REMNANT) midLight = pulsarWind(o, d, min(tStar, 1e6), pixelTurn, salt, jitter);
  else if (kind == GAS_CLOUD) {
    float at;
    midLight = youngDisc(o, d, tStar, pixelTurn, salt, star * mood, jitter, midThrough, at);
    if (at >= 0.0) midAt = at;
  }
  bool passedMid = false, passedStar = near <= 0.0;

  vec2 s = inBox(o, d, box);
  s.y = min(s.y, tStar);
  if (s.y > s.x) {
    // As many steps as its size on the screen can show
    float wide = 1.0 / max(pixelTurn * max(near, 0.6), 1e-6);  // its reach in pixels
    int steps = int(mix(14.0, mix(28.0, 68.0, quality), smoothstep(20.0, 320.0, wide)));
    // ... shared out to where the gas is: what each part of the way holds is read once, coarsely, and an empty
    // part gets a few steps too, so nothing is skipped outright
    float part[kParts];
    float wayPart = (s.y - s.x) / float(kParts), most = 0.0, total = 0.0;
    for (int k = 0; k < kParts; ++k) {
      vec3 p = o + d * (s.x + (float(k) + 0.5) * wayPart);
      vec4 g = unpackGas(textureLod(gasVolume, p / box * 0.5 + 0.5, 3.5), kind);
      part[k] = sqrt(max(g.r + g.g + g.b + g.a, 0.0));
      // A young star's jets, in the thin gas along its axis
      if (kind == GAS_CLOUD && dot(p.xz, p.xz) < 0.06) part[k] += 0.4;
      most = max(most, part[k]);
    }
    for (int k = 0; k < kParts; ++k) { part[k] += 0.15 * most + 1e-3; total += part[k]; }
    int at = 0;
    float before = 0.0;
    vec3 own = cellHash(vec3(1.0, 5.0, 3.0), salt) * 8.0;
    float front = fract(time * 0.055 + seed) * 1.6;  // how far a magnetar's last flare's light has run
    const vec3 kCloud = vec3(0.80, 1.0, 1.20), kDust = vec3(0.80, 1.10, 1.50);
    for (int i = 0; i < steps; ++i) {
      float share = (float(i) + jitter) / float(steps) * total;
      for (int k = 0; k < kParts; ++k) {
        if (at >= kParts - 1 || share < before + part[at]) break;
        before += part[at];
        ++at;
      }
      float t = s.x + (float(at) + (share - before) / part[at]) * wayPart;
      float dt = total / (float(steps) * part[at]) * wayPart;
      float level = max(log2(max(dt * 0.2, pixelTurn * t) * 80.0), 0.0);
      if (!passedMid && t > midAt) { passedMid = true; col += through * midLight; through *= midThrough; }
      if (!passedStar && t > near) { passedStar = true; col += through * star * point; }
      vec3 p = o + d * t;
      vec4 g = unpackGas(textureLod(gasVolume, p / box * 0.5 + 0.5, level), kind);
      float foot = pixelTurn * t;
      if (kind == GAS_CLOUD) {
        float r2 = dot(p, p);
        vec4 n = gasNoise(p * 14.0 + own, foot * 14.0);
        float k = g.a * max(1.0 + 1.8 * n.b + 0.8 * n.r, 0.1) * 1.0;
        vec3 a = exp(-k * kCloud * dt);
        vec3 lit = star * mood * g.rgb * scattered(dot(p, d) / sqrt(max(r2, 1e-8))) * 0.95 / (0.0016 + r2);
        col += through * lit * (1.0 - a) * vec3(0.90, 0.92, 1.02);
        col += through * dt * youngJets(p, foot, salt) * (0.4 + 0.6 * amount);
        through *= a;
      } else {
        // Finer threads than the volume holds, where there is gas
        float dense = g.a + dot(g.rgb, vec3(0.6));
        if (dense > 0.02) {
          vec4 n = gasNoise(p * 17.0 + own + 0.8 * g.rgb, foot * 17.0);
          float fine = clamp(0.45 + 2.6 * sq(max(n.g + 0.33, 0.0)) + 0.5 * n.r, 0.15, 2.6);
          g *= mix(1.0, fine, smoothstep(0.05, 0.8, dense));
        }
        float R = length(p);
        if (kind == GAS_WIND) g.rgb *= 1.0 + 0.30 * gradNoise(vec3(p / max(R, 1e-3) * 1.4) + vec3(R * 5.0 - time * 0.12), salt + 70u);
        // A flare's light runs out from the star, lighting the dust as it passes
        if (kind == GAS_RING) g.rgb *= 0.55 + flares * (3.2 * exp(-sq((R - front) / 0.05)) + 1.2 * exp(-max(front - R, 0.0) * 5.0) * step(R, front)) * smoothstep(1.6, 1.0, front);
        col += through * g.rgb * dt * amount;
        through *= exp(-kDust * g.a * dt * amount);
      }
      if (max(through.r, max(through.g, through.b)) < 0.01) break;
    }
  }
  if (!passedMid) { col += through * midLight; through *= midThrough; }
  if (!passedStar && tStar > 1e8) col += through * star * point;

  col *= shown;
  float a = shown * (1.0 - dot(through, vec3(1.0 / 3.0)));
  a = max(a, clamp(max(col.r, max(col.g, col.b)) * 0.02, 0.0, 0.01));
  if (a < 1e-4) discard;
  outColor = vec4(col / a, a);
  FRAGMENT_CORRECT_DEPTH;
}
