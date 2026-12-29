#include fragment
#include math
#include draw_block

in vec3 worldDir;

#group 3
uniform sampler2D texDepth;  // linear depth, 0 where nothing is
uniform sampler3D fogNoise;  // r smooth, g ridged, b billows, a a second smooth one

/* -- A comet's coma and tails, over the lit picture ---------------------------------
   Worked out along the view ray, not marched: cheap at any size on screen, and as sharp at any distance.

     drawUser[0]  xyz its core from the eye, w the core's radius
     drawUser[1]  xyz the way the tails go, away from the star, w how long they are
     drawUser[2]  xyz the way the dust curves to, w the dust tail's strength
     drawUser[3]  x the coma's strength, y how far out it is thick, z the gas tail's strength, w a seed
     drawUser[4]  xyz the way the gas tail goes, w the angle of a pixel (radians)

   The dust tail is a sheet in the comet's orbital plane (Finson and Probstein): a grain let go tau ago and pushed by
   the star's light with beta lies at s = beta tau^2 along the tail and w = k beta tau^3 across it. The sheet is
   thin, thicker further out, and has a soft edge where the eye flies through it. The gas tail is a bundle of rays
   straight away from the star. All of it is lit by the star alone.
   Design: doc/script/big-sights.md
----------------------------------------------------------------------------- */

const float kBend = 0.95;
const float kNoiseTexels = 128.0;
const vec3 kDust = vec3(1.0, 0.93, 0.83);

float phase(float mu, float g) { return (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * mu, 1.5); }

// The smooth noise at p, no finer than `px` of it, which a pixel covers.
float smoothNoise(vec3 p, float px) {
  return textureLod(fogNoise, p, clamp(log2(px * kNoiseTexels), 0.0, 6.0)).r;
}

// How much of a tail shows from `t` tail lengths away: from close by the eye sees through it, and it fills the view.
float fromAfar(float t) { return mix(0.09, 1.0, smoothstep(0.0, 0.7, t)); }

float tanhOf(float x) { return tanh(clamp(x, -9.0, 9.0)); }

// How much dust there is at `s` along the tail and `w` across it (tail lengths); `px` of them to a pixel.
float sheet(float s, float w, float px) {
  // None by the core itself: there it is the coma's
  float past = smoothstep(1e-4, 1e-3, s);
  if (past <= 0.0) return 0.0;
  // The core turns off its line as it rounds the star: the whole tail bends.
  w -= 0.55 * s * s;
  float tau = w / (kBend * s);
  if (tau <= 0.02 || tau > 2.2) return 0.0;
  float beta = s / (tau * tau), way = log(beta), seed = drawUser[3].w;
  float fine = px / (kBend * s);
  // What the core let go when, in outbursts; further out torn into streaks that lean across the tail.
  float burst = 0.45 + 1.1 * smoothstep(0.3, 0.75, smoothNoise(vec3(tau * 0.9 + seed, 0.31, 0.05 * way), 0.9 * fine));
  float lean = tau + 0.20 * way;
  float wide = smoothNoise(vec3(lean * 1.9 + seed, 0.17, 0.05 * way), 1.9 * fine);
  float thin = smoothNoise(vec3(lean * 5.5, 0.63 + seed, 0.06 * way), 5.5 * fine);
  float streaks = 0.30 + 1.5 * smoothstep(0.30, 0.78, 0.62 * wide + 0.38 * thin);
  streaks = mix(1.0, streaks, smoothstep(0.03, 0.35, s));
  // The grains by how hard light pushes them: most in the middle, few very fine and few heavy ones.
  float light = exp(-0.5 * pow2((way + 1.0) / 0.95));
  float ends = smoothstep(0.02, 0.22, tau) * exp(-pow2(tau / 1.25));
  float cloud = 0.6 + 0.8 * smoothNoise(vec3(s * 0.7, w * 0.9, seed), px);
  return past * burst * streaks * light * ends * cloud / (0.045 + pow(s, 0.85));
}

// How thick the sheet is at `s` along it (tail lengths).
float thickness(float s) { return 0.0015 + 0.02 * max(s, 0.0); }

// The dust the ray V crosses up to `scene`, both in tail lengths, from the eye at E from the core.
float dustAlong(vec3 V, vec3 E, vec3 a, vec3 side, vec3 across, float scene, float pixel) {
  float slant = dot(V, across), z0 = dot(E, across);
  // From outside: where the ray meets the sheet.
  float thickHere = thickness(dot(E, a));
  float in_ = 1.0 - pow2(tanhOf(z0 / thickHere));
  float d = 0.0;
  if (abs(slant) > 1e-5) {
    float t = -z0 / slant;
    vec3 p = E + V * t;
    float reach = thickness(dot(p, a)) / max(abs(slant), 0.25);
    float met = (0.5 + 0.5 * tanhOf(t / reach)) * (0.5 + 0.5 * tanhOf((scene - t) / reach));
    if (met > 0.001) {
      d += (1.0 - in_) * met * fromAfar(t) * min(1.0 / abs(slant), 4.0)
         * sheet(dot(p, a), dot(p, side), max(t, 0.0) * pixel * min(1.0 / abs(slant), 8.0));
    }
  }
  // From inside of it: what lies round the eye. By the head that is the coma and what the core lets go.
  float out_ = smoothstep(0.004, 0.03, length(E));
  if (in_ * out_ > 0.001) {
    float to = min(8.0 * thickHere, scene);
    float path = abs(slant) > 1e-3 ? (tanhOf((z0 + slant * to) / thickHere) - tanhOf(z0 / thickHere)) / (2.0 * slant)
                                   : 0.5 * to / thickHere * in_;
    vec3 p = E + V * min(4.0 * thickHere, 0.5 * scene);
    d += 0.10 * in_ * out_ * path * sheet(dot(p, a), dot(p, side), 4.0 * thickHere * pixel);
  }
  return d;
}

// The gas tail's glow along V: rays straight away from the star, waving a little.
float gasAlong(vec3 V, vec3 C, float L, float scene) {
  vec3 way = drawUser[4].xyz;
  float seed = drawUser[3].w;
  // Where the ray comes nearest to the tail's middle line.
  float b = dot(V, way), d0 = dot(-C, V), e0 = dot(-C, way), den = max(1.0 - b * b, 1e-4);
  float t = (b * e0 - d0) / den, s = (e0 - b * d0) / den;
  if (s <= 0.0) return 0.0;
  float sl = s / L, wide = L * (0.0025 + 0.030 * pow(sl, 0.8));
  float met = smoothstep(-wide, wide, t) * smoothstep(-wide, wide, scene - t);
  if (met <= 0.0) return 0.0;
  vec3 gap = V * t - C - way * s;
  float px = max(t, 0.0) * drawUser[4].w / wide;
  float h = dot(gap, normalize(cross(V, way) + vec3(0.0, 1e-7, 0.0))) / wide;
  h += 0.8 * (smoothNoise(vec3(sl * 1.7 + seed, 0.2, 0.4), 0.0) - 0.5) * smoothstep(0.05, 0.5, sl);
  if (abs(h) > 3.0) return 0.0;
  float rays = smoothNoise(vec3(h * 0.85 + seed, sl * 0.28, 0.5), 0.85 * px);
  float hair = smoothNoise(vec3(h * 2.9, sl * 0.5 + seed, 0.1), 2.9 * px);
  float knots = 0.6 + 0.8 * smoothNoise(vec3(sl * 5.0, h * 0.25, seed), 0.25 * px);
  float threads = (0.15 + 2.2 * pow2(smoothstep(0.3, 0.85, 0.6 * rays + 0.4 * hair))) * knots;
  // Looking along them they run into one another
  float d = exp(-h * h) * mix(0.35, threads, smoothstep(0.06, 0.45, den));
  float along = exp(-sl * 1.5) / (0.12 + pow(sl, 0.5)) * smoothstep(0.0, 0.004, sl);
  return met * fromAfar(1.5 * t / L) * d * along / sqrt(max(den, 0.25));
}

void main() {
  vec3 V = normalize(worldDir), C = drawUser[0].xyz, a = drawUser[1].xyz, side = drawUser[2].xyz;
  float L = drawUser[1].w;
  float scene = texture(texDepth, uv).x;
  if (scene <= 0.0) scene = 1e12;
  vec3 S = ubo_starLight.xyz, light = vec3(0.0);
  // The star's light goes on along the tails: brightest looking back toward the star
  float look = 0.35 + 0.65 * phase(-dot(V, a), 0.32);
  float T = 1.0;

  if (drawUser[2].w > 0.0) {
    float d = drawUser[2].w * dustAlong(V, -C / L, a, side, normalize(cross(a, side)), scene / L, drawUser[4].w);
    // Dust in front of dust: what is thick shades itself
    light += S * kDust * look * (1.0 - exp(-1.8 * d)) / 1.8;
    T *= exp(-3.0 * d);
  }
  if (drawUser[3].z > 0.0) {
    light += vec3(0.16, 0.36, 1.0) * (1.0 - exp(-1.4 * drawUser[3].z * gasAlong(V, C, L, scene))) / 1.4;
  }

  // The coma: gas and dust going out evenly, 1 / r^2, seen whole, drawn out toward the tails.
  if (drawUser[3].x > 0.0) {
    float t0 = dot(C, V), U = drawUser[3].y;
    vec3 off = V * t0 - C;
    float b = length(off) / U, tail = dot(off, a) / U;
    b *= 1.0 - 0.45 * tail / (b + abs(tail) + 0.3);
    float seen = 0.5 + atan(t0 / U / (b + 0.3)) / PI - max(0.0, 0.5 - atan((scene - t0) / U / (b + 0.3)) / PI);
    float d = drawUser[3].x * seen * exp(-0.35 * b) / (b + 0.06);
    float halo = drawUser[3].x * seen * exp(-0.6 * b) * 0.55;
    light = light * exp(-0.10 * d) + S * kDust * look * 0.25 * d
          + vec3(0.26, 0.72, 0.62) * dot(S, vec3(0.33)) * 0.30 * halo;
    T *= exp(-0.4 * d);
  }
  if (!all(equal(light, light)) || !(T >= 0.0)) { light = vec3(0.0); T = 1.0; }
  outColor = vec4(light, 1.0 - T);
}
