#include common
#include view_block
#include vertex_base
#include math
#include noise
#include lava_field
#include scattering2
#include planet_material
#include draw_block

/* `fullscreen_ray` for a planet's clouds (light/clouds), with the smoke over its volcanoes near the eye: which of its
   vents smoke is the same all over the view, so they are found here, once a corner.
     - Its great volcanoes (include/volcano) and its erupting calderas (include/lava_field) stand under columns up to
       some twenty kilometres high; small vents along its lava smoke too, some kilometres high.
     - The five that look largest from the eye are kept, the nearest first.
   The group-2 DrawBlock is the planet's: drawUser[0].x its radius (metres), y metres of height per unit of its surface
   map's. */

out vec3 worldDir;
// xyz the vent's direction (unit), w how high its smoke rises (metres; 0 none)
flat out vec4 plumeAt0;
flat out vec4 plumeAt1;
flat out vec4 plumeAt2;
flat out vec4 plumeAt3;
flat out vec4 plumeAt4;
// x the ground's height there (metres), y the vent's radius (metres), z how thick its smoke is, w its salt
flat out vec4 plumeOf0;
flat out vec4 plumeOf1;
flat out vec4 plumeOf2;
flat out vec4 plumeOf3;
flat out vec4 plumeOf4;

const int kPlumes = 5;
// The small vents' lattice (cells a radian): one every 25 km or so on an Earth.
const float kSmallVents = 250.0;
// How far off smoke shows (metres).
const float kPlumeFarM = 400000.0;

vec4 plumeAt[kPlumes];
vec4 plumeOf[kPlumes];
float plumeLarge[kPlumes];  // how large each looks

void keepPlume(vec3 up, float highM, float wideM, float dense, float salt, vec3 eyeP) {
  float groundM = max((textureLod(surface, up, 0.0).x - 0.5) * drawUser[0].y, 0.0);
  float offM = length(up * (1.0 + groundM / drawUser[0].x) - eyeP) * drawUser[0].x;
  if (offM > kPlumeFarM) return;
  float large = highM / (offM + 0.5 * highM);
  int least = 0;
  for (int i = 1; i < kPlumes; ++i) if (plumeLarge[i] < plumeLarge[least]) least = i;
  if (large <= plumeLarge[least]) return;
  plumeLarge[least] = large;
  plumeAt[least] = vec4(up, highM);
  plumeOf[least] = vec4(groundM, wideM, dense, salt);
}

void findPlumes(vec3 eyeP) {
  vec3 up = normalize(eyeP);
  int n = volcanoCount(volcanoes);
  for (int i = 0; i < kVolcanoes; ++i) {
    if (i >= n) break;
    vec4 v = volcanoAt(i, seed);
    float size = noise(vec4(v.xyz, seed + 7.0));
    keepPlume(v.xyz, mix(13000.0, 24000.0, size), 900.0, 1.0, size, eyeP);
  }
  if (lava <= 0.0) return;
  vec3 so = lavaSeedOffset(seed);
  vec3 first = floor(up * kLavaCalderas + so - 0.5);
  for (int i = 0; i < 8; ++i) {
    vec3 c = first + vec3(float(i & 1), float((i >> 1) & 1), float(i >> 2));
    vec3 own = cellHash(c, 5112u), inside = 0.35 + 0.3 * cellHash(c, 5111u);
    bool erupts;
    lavaCaldera(c, own, inside, so, erupts);
    if (erupts) keepPlume(normalize(c + inside - so), mix(8000.0, 20000.0, own.z), 700.0, 1.0, own.y, eyeP);
  }
  first = floor(up * kSmallVents + so) - 1.0;
  for (int i = 0; i < 27; ++i) {
    vec3 c = first + vec3(float(i % 3), float((i / 3) % 3), float(i / 9));
    vec3 own = cellHash(c, 5210u);
    vec3 at = c + 0.2 + 0.6 * cellHash(c, 5211u) - so;
    // One a cell the ground runs through, where its lava lies near; those at the edge of the cells looked at not yet.
    if (own.x > 0.6 || abs(length(at) - kSmallVents) > 0.4) continue;
    vec3 there = normalize(at);
    float off = textureLod(surface, there, 0.0).w * 0.01;
    float shown = 1.0 - smoothstep(0.7, 0.95, length(there - up) * kSmallVents);
    if (off > 0.0025 || off < -0.004 || shown <= 0.0) continue;
    keepPlume(there, mix(900.0, 3600.0, own.y * own.y) * shown, 60.0, 0.6 * shown, own.z, eyeP);
  }
}

void main() {
  vec2 ndc = 2.0 * vertex_position.xy - 1.0;
  // The near plane's point (`fullscreen_ray`).
  vec4 p2 = mProjInv * vec4(ndc, -1.0, 1.0);
  p2 /= p2.w;
  worldDir = mat3(mViewInv) * p2.xyz;

  for (int i = 0; i < kPlumes; ++i) {
    plumeAt[i] = vec4(0.0, 1.0, 0.0, 0.0);
    plumeOf[i] = vec4(0.0);
    plumeLarge[i] = 0.004;
  }
  vec3 eyeP = transpose(mat3(mWorldIT)) * (eye - mWorld[3].xyz);
  eyeP *= length(eye - mWorld[3].xyz) / drawScale.x / max(length(eyeP), 1e-30);
  if (style < 0.5 && air > 0.0 && (volcanoes > 0.0 || lava > 0.0)) {
    findPlumes(eyeP);
    // The nearest first.
    for (int i = 1; i < kPlumes; ++i) {
      for (int k = i; k > 0; --k) {
        vec4 a = plumeAt[k - 1], b = plumeAt[k], c = plumeOf[k - 1], d = plumeOf[k];
        if (b.w <= 0.0 || (a.w > 0.0 && dot(a.xyz, eyeP) >= dot(b.xyz, eyeP))) break;
        plumeAt[k - 1] = b;
        plumeAt[k] = a;
        plumeOf[k - 1] = d;
        plumeOf[k] = c;
      }
    }
  }
  plumeAt0 = plumeAt[0];
  plumeAt1 = plumeAt[1];
  plumeAt2 = plumeAt[2];
  plumeAt3 = plumeAt[3];
  plumeAt4 = plumeAt[4];
  plumeOf0 = plumeOf[0];
  plumeOf1 = plumeOf[1];
  plumeOf2 = plumeOf[2];
  plumeOf3 = plumeOf[3];
  plumeOf4 = plumeOf[4];

  gl_Position = vec4(ndc, 0.0, 1.0);
  uv = vertex_uv.xy;
}
