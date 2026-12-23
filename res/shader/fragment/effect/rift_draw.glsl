#include fragment
#include math
#include draw_block
#include scene_depth

// A rift: a jagged tear standing in space, remnant crusted along its lips and
// a dark place seen through it.
//
// The tear is a surface turned about its own long axis to face the camera, so
// it never thins to a line; what lies inside is drawn in layers that slide
// against each other as the camera moves (parallax), which gives it depth. As
// the rift wakes the lips draw apart, the light in it brightens, and
// something far down starts to beat.
//
// Draw-block contract (the vertex stage is billboard/explosion_draw.glsl):
// drawUser[0] = (time, seed, restless 0..1, strength 0..1), drawUser[1] =
// (origin.xyz, size), drawUser[2] = (camera up.xyz, crust left 0..1),
// drawUser[3] = (long axis.xyz, flash 0..1). Origin is camera-relative;
// `size` is half the tear's length.

#define time (drawUser[0].x)
#define seed (drawUser[0].y)
#define restless (drawUser[0].z)
#define strength (drawUser[0].w)
#define origin (drawUser[1].xyz)
#define size (drawUser[1].w)
#define crust (drawUser[2].w)
#define axis (drawUser[3].xyz)
#define flash (drawUser[3].w)

float hash12(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), f.x),
             mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
  float s = 0.0, a = 0.5;
  for (int i = 0; i < 4; i++) {
    s += a * vnoise(p);
    p = p * 2.07 + 17.3;
    a *= 0.5;
  }
  return s;
}

// How far (in half-lengths) a point is outside the tear: below 0, inside it.
float tear(vec2 p, float open) {
  float y = p.y;
  float body = max(0.0, 1.0 - y * y);
  float bend = 0.22 * (vnoise(vec2(y * 1.7 + seed, 3.1)) - 0.5)
             + 0.09 * (vnoise(vec2(y * 6.0 + seed, 9.7)) - 0.5)
             + 0.030 * (vnoise(vec2(y * 23.0 + seed, 1.3)) - 0.5);
  float sideNoise = p.x > bend ? 5.0 : 11.0;
  float w = open * pow(body, 0.75)
          * (0.62 + 0.75 * vnoise(vec2(y * 4.5 + seed, sideNoise)))
          + 0.020 * body * (vnoise(vec2(y * 40.0 + seed, sideNoise)) - 0.3);
  float past = max(0.0, abs(y) - 1.0);
  return length(vec2(max(0.0, abs(p.x - bend) - w), past)) - max(0.0, min(w - abs(p.x - bend), 1.0 - abs(y)));
}

void main() {
  vec3 rd = normalize(pos - eye);
  vec3 toC = origin - eye;
  vec3 v = normalize(axis);
  vec3 u = cross(normalize(toC), v);
  float ul = length(u);
  if (ul < 1e-3) discard;
  u /= ul;
  vec3 n = cross(u, v);
  float dn = dot(rd, n);
  if (abs(dn) < 1e-4) discard;
  float t = dot(toC, n) / dn;
  if (t <= 0.0 || t >= readSceneDepthWorld()) discard;
  vec3 hit = rd * t - toC;
  vec2 p = vec2(dot(hit, u), dot(hit, v)) / max(size, 1e-6);
  float reach = length(p * vec2(1.0, 0.8));
  if (reach > 1.7) discard;

  float beat = pow(0.5 + 0.5 * sin(time * (1.1 + 2.6 * restless) + seed), 3.0);
  float open = 0.085 + 0.10 * restless + 0.012 * sin(time * 0.7 + seed) + 0.03 * restless * beat + 0.25 * flash;
  float d = tear(p, open);

  vec3 cold = vec3(0.60, 0.55, 1.00);
  vec3 hot = vec3(0.96, 0.86, 1.00);
  vec3 lit = mix(cold, hot, 0.35 + 0.4 * restless);
  vec3 col = vec3(0.0);
  float a = 0.0;

  if (d < 0.0) {
    // Through it: layers further and further down, each slower to slide by
    vec2 slide = vec2(dot(rd, u), dot(rd, v)) / max(abs(dn), 0.2);
    float inside = smoothstep(0.0, 0.05, -d);
    for (int i = 1; i <= 4; i++) {
      float z = 0.35 * float(i) * float(i);
      vec2 q = p + slide * z;
      float swirl = fbm(q * vec2(5.0, 2.2) / (1.0 + 0.35 * z) + vec2(seed + float(i) * 7.0, -time * 0.05 * float(i)));
      col += mix(vec3(0.20, 0.12, 0.42), vec3(0.42, 0.20, 0.62), float(i) * 0.25)
           * smoothstep(0.52, 0.85, swirl) * (0.55 / float(i)) * (0.6 + 0.9 * restless);
    }
    vec2 deep = p + slide * 6.0;
    float far = exp(-dot(deep, deep) * 1.6);
    col += vec3(1.0, 0.72, 0.95) * far * (0.10 + 1.6 * restless * beat);
    col *= inside;
    col += lit * exp(d * 42.0) * 1.5;
    a = 1.0;
  } else {
    // The lips: a hot line, and crust standing off it in splinters
    float line = exp(-d * 95.0);
    vec2 g = vec2(p.y * 46.0 + p.x * 20.0 + seed, p.x * 40.0 - p.y * 14.0);
    float splinter = vnoise(g) * 0.65 + vnoise(g * 2.6 + 5.0) * 0.35;
    float band = smoothstep(0.17, 0.0, d - 0.05 * vnoise(vec2(p.y * 9.0 + seed, 2.0)));
    float bare = 0.98 - 0.36 * crust;
    float rock = step(0.02, crust) * smoothstep(bare, bare + 0.06, splinter * 0.75 + 0.6 * band);
    float glint = pow(vnoise(g * 1.7 + floor(time * 0.8 + p.y * 3.0)), 9.0);
    vec3 stone = mix(vec3(0.02, 0.015, 0.04), vec3(0.30, 0.23, 0.44), splinter * splinter) + lit * (glint * 1.6 + 0.30 * exp(-d * 22.0));
    // Its light on the dust round it, in long streaks away from the tear
    float streak = 0.35 + 0.65 * fbm(vec2(p.y * 7.0 + seed, p.x * 0.9 - sign(p.x) * time * 0.06));
    float glow = (0.34 * exp(-d * 11.0) + 0.10 * exp(-d * 3.6) * streak) * (0.75 + 0.8 * restless * (0.5 + beat));
    glow *= smoothstep(1.7, 0.9, reach);
    col = stone * rock + lit * line * 1.7 + cold * glow;
    a = clamp(max(rock * 0.96, line + glow * 0.55), 0.0, 1.0);
  }

  float burst = flash * exp(-max(d, 0.0) * 3.4) * smoothstep(1.7, 0.5, reach);
  col += lit * burst * 2.0;
  a = clamp(a + burst, 0.0, 1.0);
  col *= strength;
  a *= smoothstep(0.0, 0.6, strength);
  if (a < 0.002) discard;
  outColor = vec4(col / (d < 0.0 ? 1.0 : max(a, 0.02)), a);
}
