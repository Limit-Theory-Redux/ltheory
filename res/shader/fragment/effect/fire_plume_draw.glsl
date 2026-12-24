#include fragment
#include fog
#include math
#include dither
#include lattice_noise
#include space_fog
#include gas_column
#include thermal_glow

// What a burning hull lets out through a breach, as a volume sampled along each pixel's ray (one quad cut
// to its outline, vertex/billboard/plume packs it). In empty space there is no air to feed a flame or to
// lift it: what burns, burns inside on the air and fuel aboard, and is blown out as a jet. It flies
// straight on at the speed it left with, so the jet opens evenly, its streaks run straight out from the
// breach, and a cough of the fire travels down it. It leaves yellow-hot and thick with soot, and thins
// and cools as it opens, through orange and red to grey smoke that only the star lights. Embers fly in it.
// Premultiplied alpha: the soot darkens what is behind it, the hot gas adds its light.
// Style 1 is a leak instead: air, freezing as it leaves into a mist the star lights, and sparks in it.

// The breach against the eye; the style (0 fire, 1 leak).
flat in vec4 vNozzle;
// The unit direction it leaves in; its length.
flat in vec4 vBack;
// Its half width at the tip, its seed, its strength (0 out .. 1 full), samples a ray.
flat in vec4 vLook;
flat in vec4 vColor;
flat in vec3 vAcross;
// Its half width at the breach, as a share of the tip's.
flat in float vRoot;
in float vFog;

#group 3
uniform sampler3D noiseVolume; // gen/fog_noise: r smooth, g ridged, b billows, a a second smooth one

#define leaking (vNozzle.w > 0.5)
#define seed (vLook.y)
#define strength (vLook.z)
#define samples (vLook.w)
#define root (vRoot)
#define time shaderTime
#define MAX_SAMPLES 10
// How strongly the gas absorbs, per half width of the breach at full density.
#define FIRE_ABSORPTION 2.6
#define LEAK_ABSORPTION 0.7
// The gas's speed, in jet lengths a second.
#define FIRE_SPEED 1.5
#define LEAK_SPEED 2.6
// The fire's gas as it leaves, in kelvin, and how it cools by its width.
#define FIRE_KELVIN 3300.0
#define COOLING 0.40

// The volume at `q` (its cells). Its time offsets wrap with it (8 cells).
vec4 volume(vec3 q, float lod) { return textureLod(noiseVolume, q * 0.125, lod); }

// How hard it blows, for the gas that is `t` of the way down the jet now: what left the breach `t` ago.
float cough(float t, float speed) {
  float left = time * speed - t;
  int own = int(seed * 7.0);
  return 0.35 + 0.95 * valueNoise1(left * 2.3, own, 23u) * (0.6 + 0.7 * valueNoise1(left * 9.0, own, 29u));
}

// Embers or sparks: points that fly straight out from the breach, drawn as short streaks where the ray
// passes the jet's axis. `side` across the jet (-1 .. 1), `t` along it.
float embers(float side, float t, float speed, float lanes, float share) {
  float lane = floor(side * lanes);
  float own = latticeValue(ivec3(int(lane), int(seed * 7.0), 3), 0x6b1u);
  float along = t * 2.2 - time * speed * 1.6 * (0.7 + 0.8 * own) - own * 17.0;
  float cell = floor(along);
  float h = latticeValue(ivec3(int(lane), int(cell), int(seed * 7.0)), 0x3c5u);
  float place = 0.25 + 0.5 * fract(h * 57.0);
  float off = (side * lanes - lane - place) / lanes;
  float thin = max(0.012, 0.7 * vColor.a);
  float streak = 1.0 - smoothstep(0.0, 0.045, abs(along - cell - 0.5));
  return step(1.0 - share, h) * exp(-pow2(off / thin)) * (0.012 / thin) * streak * (1.0 - smoothstep(0.5, 1.0, t));
}

void main() {
  vec3 d = normalize(pos - eye);
  vec3 a = vNozzle.xyz, back = vBack.xyz;
  float len = vBack.w, width = vLook.x, breach = width * root;
  float n = clamp(samples, 2.0, float(MAX_SAMPLES));
  GasRay ray;
  if (!gasRay(a, back, len, breach, width, d, n, ray)) discard;

  vec3 across = vAcross, up = cross(back, across);
  float jitter = ditherAt(gl_FragCoord.xy);
  float speed = leaking ? LEAK_SPEED : FIRE_SPEED;
  // The volume's mip at a pixel's size (16 texels a cell, about two cells a half width).
  float lod = max(log2(max(vColor.a * 32.0, 1e-3)), 0.0);
  vec3 starlight = ubo_starLight.xyz * (0.30 + 0.5 * pow(saturate(0.5 + 0.5 * dot(d, starDir)), 6.0));
  vec3 lit = starlight + spaceFogColor(d) * 0.35;

  vec3 light = vec3(0.0);
  float through = 1.0, depth = 0.0;
  for (int i = 0; i < MAX_SAMPLES; i++) {
    if (float(i) >= n || through < 0.05) break;
    float ds;
    float s = gasSample(ray, float(i) + jitter, ds);
    vec3 p = d * s - a;
    float along = dot(p, back);
    float t = saturate(along / len);
    float w = mix(1.0, 1.0 / root, t);
    vec2 u = vec2(dot(p, across), dot(p, up)) / (breach * w);
    float r = length(u);
    // A streak keeps its place across the jet, and runs down it.
    float run = mod(time * speed * 2.0, 8.0);
    vec4 broad = volume(vec3(u * 1.7 + vec2(seed, seed * 0.37), t * 2.0 - run), lod);
    vec4 fine = volume(vec3(u * 4.2 + vec2(seed * 0.71, seed), t * 4.0 - mod(run * 2.0, 8.0)), lod + 1.0);
    float n0 = 0.5 + 1.7 * (broad.r - 0.51);
    float streaks = smoothstep(0.30, 0.72, 0.62 * broad.g + 0.38 * fine.g);
    float gust = cough(t, speed);
    float body = 1.0 - smoothstep(0.25, 0.95, r + 0.5 * (n0 - 0.5) + 0.22 * (0.5 - fine.r));
    float ends = 1.0 - smoothstep(0.35, 1.0, t);
    float gas = body * ends * gust * mix(1.0, 0.12 + 1.5 * streaks, smoothstep(1.2, 3.0, w));
    if (gas <= 0.002) continue;
    // Thinner as it opens (less than by its width's square: the soot clots).
    float thin = pow(w, -1.35);
    vec3 glow;
    float opacity;
    if (leaking) {
      opacity = LEAK_ABSORPTION;
      glow = lit * vec3(0.92, 0.97, 1.05) + vec3(0.03, 0.04, 0.055);
    } else {
      opacity = FIRE_ABSORPTION;
      float kelvin = FIRE_KELVIN * pow(w, -COOLING) * (1.06 - 0.22 * r) * (0.80 + 0.20 * gust + 0.22 * n0);
      float cooled = 1.0 - smoothstep(900.0, 1700.0, kelvin);
      glow = thermalGlow(kelvin) * 1.7 + lit * (0.14 + 0.22 * cooled);
    }
    float hidden = 1.0 - exp(-gas * thin * strength * opacity * ds / breach);
    light += through * hidden * glow;
    depth += through * hidden * s;
    through *= 1.0 - hidden;
  }
  float alpha = 1.0 - through;

  vec3 p = d * ray.mid - a;
  float t = dot(p, back) / len;
  if (t > 0.0 && t < 1.0) {
    float side = dot(p, normalize(cross(back, d) + 1e-9)) / (breach * mix(1.0, 1.0 / root, t));
    float hot = leaking ? embers(side, t, speed, 9.0, 0.24) : embers(side, t, speed * 0.8, 13.0, 0.36);
    light += thermalGlow((leaking ? 3500.0 : 3000.0) * (1.0 - 0.35 * t)) * hot * (leaking ? 4.5 : 3.2) * strength;
    alpha = max(alpha, 1e-4);
  }
  if (alpha + light.r < 0.002) discard;
  float where = depth > 0.0 ? depth / max(1.0 - through, 1e-6) : ray.mid;
  outColor = vec4(light, saturate(alpha)) * vFog;
  float view = -(mView * vec4(d * where, 0.0)).z;
  gl_FragDepth = log2(1.0 + max(view, 0.0)) * (0.5 * Fcoef);
}
