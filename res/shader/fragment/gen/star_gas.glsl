#include fragment
#include math
#include noise
#include planet_detail
#include star_surface
#include star_gas

// The gas round a star, one slice of its volume (include/star_gas): baked once per star, from its seed.

#group 2
layout(std140) uniform Params {
  float slice;   // z of the slice
  float cells;   // texels per side of the volume
  float kind;    // which gas (GAS_REMNANT ..)
  float seed;    // 0..1
  float amount;  // 0..1 how much of a young star's cloud is left
};

const mat3 kTurn = mat3(0.36, 0.48, -0.80, -0.80, 0.60, 0.0, 0.48, 0.64, 0.60);

vec3 warp(vec3 p, int octaves, uint salt) {
  return vec3(surfaceFbm(p, octaves, salt), surfaceFbm(p + 31.7, octaves, salt + 3u), surfaceFbm(p - 17.3, octaves, salt + 5u));
}

// Threads that branch: each finer set grows only along the set before it. `foot`: a texel's size, in `p`.
float threads(vec3 p, int octaves, float thin, float foot, uint salt) {
  float sum = 0.0, along = 1.0, amp = 1.0, f = 1.0;
  for (int i = 0; i < octaves; ++i) {
    float seen = 1.0 - smoothstep(0.25, 0.7, foot * f);
    if (seen <= 0.0) break;
    float l = along / (1.0 + sq(gradNoise(p, salt + uint(i)) * thin));
    sum += l * amp * seen;
    along = clamp(l * 2.6 + 0.10, 0.0, 1.0);
    amp *= 0.80;
    f *= 1.95;
    p = kTurn * p * 1.95 + 5.3;
  }
  return sum;
}

// Clouds with rounded heads and creases between them.
float puffs(vec3 p, int octaves, float foot, uint salt) {
  float a = 0.0, w = 0.5, f = 1.0;
  for (int i = 0; i < octaves; ++i) {
    float seen = 1.0 - smoothstep(0.3, 0.8, foot * f);
    if (seen <= 0.0) break;
    a += w * seen * (abs(gradNoise(p, salt + uint(i))) * 2.0 - 0.45);
    p = kTurn * p * 2.04 + 3.1;
    f *= 2.04;
    w *= 0.56;
  }
  return a;
}

// A pulsar's remnant at `p`: `light` what it glows with there, the return how much it hides.
float remnant(vec3 p, float foot, uint salt, out vec3 light) {
  vec3 e = p / vec3(0.92, 1.28, 1.0);
  float R = length(e);
  vec3 n = e / max(R, 1e-4);
  // The light its wind's particles give off as they turn round the field: smooth, combed into fibres
  vec3 w = e * 2.2 + 0.7 * warp(e * 1.6, 3, salt + 60u);
  float haze = smoothstep(0.86, 0.10, R + 0.35 * surfaceFbm(e * 2.0, 3, salt + 61u));
  float comb = 0.55 + 1.1 * sq(clamp(1.0 - abs(gradNoise(w * vec3(1.2, 5.0, 1.2), salt + 62u)) * 1.6, 0.0, 1.0));
  light = vec3(0.36, 0.50, 0.86) * haze * comb * (0.35 + 0.9 * exp(-sq(R / 0.33))) * 0.34;
  // The star's own gas, torn into threads where the wind pushes through it, cells between them
  float outer = 0.84 + 0.42 * surfaceFbm(n * 1.7 + 2.0, 4, salt + 40u);
  float inner = 0.52 + 0.55 * surfaceFbm(n * 2.1 - 4.0, 3, salt + 41u);
  float body = smoothstep(outer + 0.03, outer - 0.14, R) * smoothstep(inner - 0.16, inner + 0.05, R);
  if (body <= 0.002) return 0.0;
  vec3 q = e - n * R * 0.35;  // drawn out away from the star
  q += 0.20 * warp(q * 2.6, 4, salt + 42u) + 0.045 * warp(q * 11.0, 4, salt + 45u);
  float f = threads(q * 4.3, 7, 15.0, foot * 4.3, salt + 10u);
  float fine = threads(q * 13.0 + 9.0, 5, 11.0, foot * 13.0, salt + 24u);
  // Whole regions of it are thin, others crowded: the wind has broken out through the thin ones
  float crowd = smoothstep(-0.16, 0.30, surfaceFbm(e * 2.0 + 13.0, 3, salt + 47u) + 0.10);
  float glow_ = (pow(f, 3.2) * 0.42 + 0.16 * fine * fine * smoothstep(0.35, 1.2, f)) * body * mix(0.10, 1.7, crowd);
  // Hydrogen and nitrogen red, sulphur gold, oxygen green and blue, in regions of their own
  float kind_ = surfaceFbm(e * 2.3 + 7.0, 4, salt + 50u) + 0.35 * (R - 0.75);
  float part = surfaceFbm(e * 7.0 - 7.0, 4, salt + 52u);
  vec3 c = mix(mix(vec3(0.32, 0.72, 0.78), vec3(0.36, 0.80, 0.42), smoothstep(-0.25, 0.0, part)),
    mix(vec3(1.0, 0.62, 0.22), vec3(1.0, 0.26, 0.09), smoothstep(-0.05, 0.22, part + kind_)),
    smoothstep(-0.22, 0.02, kind_ + 0.35 * part));
  light += (c * glow_ + (0.45 * c + vec3(0.55, 0.484, 0.44)) * glow_ * glow_ * 0.55) * (0.70 + 3.0 * exp(-sq(R / 0.62)));
  return 9.0 * f * f * body * smoothstep(0.02, 0.35, part);
}

// What a Wolf-Rayet star has thrown off, at `p`.
float windGas(vec3 p, float foot, uint salt, out vec3 light) {
  float R = length(p);
  vec3 n = p / max(R, 1e-4);
  light = vec3(0.0);
  // Thrown off in bursts, broken into clumps
  float lumps = surfaceFbm(n * 1.5 + 2.0, 4, salt + 40u), sector = surfaceFbm(n * 3.3, 4, salt + 43u);
  float outer = 0.72 + 0.75 * lumps + 0.35 * sector;
  float body = smoothstep(outer + 0.05, outer - 0.26, R) * smoothstep(0.10, 0.34, R + 0.5 * sector) * smoothstep(1.10, 0.95, R);
  if (body <= 0.002) return 0.0;
  vec3 bent = n + 0.26 * warp(n * 6.0 + R, 4, salt + 45u) + 0.57 * warp(n * 2.0 + R * 1.2, 3, salt + 46u);
  float fine = foot * 3.1 / max(R, 0.1);
  // Their faces toward the star lit: thinner a little nearer to it than here
  float here = puffs(bent * 3.1 + n * R * 5.5, 7, fine, salt + 10u) + 0.9 * lumps;
  float nearer = puffs(bent * 3.1 + n * (R - 0.05) * 5.5, 5, fine, salt + 10u) + 0.9 * lumps;
  float dense = smoothstep(0.14, 0.50, here + 0.80 * surfaceFbm(p * 1.6 + 3.0, 3, salt + 48u));
  float face = clamp((here - nearer) * 3.0 + 0.42, 0.04, 1.6);
  float tails = threads((n + 0.19 * (bent - n)) * 21.0 + n * R * 1.8, 4, 7.0, foot * 21.0 / max(R, 0.1), salt + 30u);
  vec3 c = mix(vec3(1.0, 0.70, 0.58), vec3(1.0, 0.26, 0.24), smoothstep(0.06, 0.50, R + 0.3 * sector));
  c = mix(c, vec3(0.62, 0.16, 0.07), smoothstep(0.55, 0.95, R + 0.5 * lumps));
  light = c * (dense * face * face * 2.4 + 0.40 * dense * tails * tails + 0.012) / (0.16 + 1.9 * R * R) * body * 1.25;
  return dense * body * 7.0;
}

// The dust of a young star's cloud at `p`: `rough` for the way the star's light takes through it.
float cloudDust(vec3 p, bool rough, float foot, uint salt) {
  float rc = length(p.xz), ay = abs(p.y), r = length(p);
  // Two hollows its jets have blown open, walls that flare and are ragged
  float ragged = surfaceFbm(p * 3.2, rough ? 2 : 5, salt + 3u);
  float wall = pow(max(ay, 1e-4) / 1.15, 0.62) * 0.52 * (1.0 + 0.9 * ragged);
  float open_ = smoothstep(wall * 1.06, wall * 0.86, rc);
  float c = 1.0;
  if (!rough) {
    // It streams in along the walls: drawn out along the way to the star
    vec3 q = p * 0.55 + 0.16 * warp(p * 2.3, 3, salt + 6u) + 0.03 * warp(p * 11.0, 2, salt + 8u);
    c = 0.25 + 4.16 * sq(max(puffs(q * 3.6, 7, foot * 3.6, salt + 10u) + 0.32, 0.0));
  }
  return 1.65 * c * smoothstep(1.0, 0.45, r + 0.4 * ragged) / pow(max(r, 0.05), 1.15) * mix(1.0, 0.035, open_) * amount;
}

float cloud(vec3 p, float foot, uint salt, out vec3 light) {
  // How much of the star's light gets here: less of the blue
  float tau = 0.0;
  for (int i = 0; i < 12; ++i) {
    float f = (float(i) + 0.5) / 12.0;
    tau += cloudDust(p * f * f, true, 0.2, salt) * 2.0 * f / 12.0;
  }
  light = exp(-tau * length(p) * vec3(0.80, 1.0, 1.20) * 0.28);
  return cloudDust(p, false, foot, salt);
}

// The dust round a magnetar, swept into a leaning, uneven ring.
float ringDust(vec3 p, float foot, uint salt, out vec3 light) {
  vec3 q = p + 0.10 * warp(p * 2.4, 4, salt + 40u);
  float rc = length(q.xz);
  float a = 0.74 + 0.10 * gradNoise(vec3(normalize(q.xz + 1e-5) * 1.3, 4.0), salt + 41u);
  float d = length(vec2((rc - a) / 0.085, q.y / 0.17));
  float body = exp(-d * d * 0.8) + 0.10 * exp(-sq((length(p) - 0.62) / 0.26));
  float uneven = 0.18 + 1.5 * smoothstep(-0.25, 0.45, surfaceFbm(vec3(normalize(q.xz + 1e-5) * 1.1, q.y * 1.5), 3, salt + 42u) + 0.12);
  float torn = threads(q * 5.0 + 3.0, 6, 9.0, foot * 5.0, salt + 43u);
  float lumps = sq(max(puffs(q * 4.0, 6, foot * 4.0, salt + 44u) + 0.42, 0.0));
  float g = body * uneven * (0.25 * torn * torn + 1.6 * lumps) * smoothstep(1.08, 0.95, length(p.xz));
  light = mix(vec3(1.0, 0.30, 0.16), vec3(1.0, 0.62, 0.40), smoothstep(0.1, 1.2, g)) * g * 1.5;
  return g * 1.5;
}

void main() {
  uint salt = uint(seed * 65535.0);
  vec3 p = (vec3(floor(uv * cells), slice) + 0.5) / cells * 2.0 - 1.0;
  // It thins to nothing before the box's faces, or they would cut it off in a straight line
  vec3 in_ = 1.0 - abs(p);
  float fade = smoothstep(0.02, 0.22, min(in_.x, min(in_.y, in_.z)));
  p *= gasBox(kind);
  float foot = 1.4 / cells;
  vec3 light;
  float depth;
  if (kind == GAS_REMNANT) depth = remnant(p, foot, salt, light);
  else if (kind == GAS_WIND) depth = windGas(p, foot, salt, light);
  else if (kind == GAS_CLOUD) depth = cloud(p, foot, salt, light);
  else depth = ringDust(p, foot, salt, light);
  // (what a cloud's texel holds as light is a share of its star's, which its depth alone fades)
  outColor = packGas(kind == GAS_CLOUD ? light : light * fade, depth * fade, kind);
}
