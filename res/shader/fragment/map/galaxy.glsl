#include common
#include math
#include galaxy_params

/* The galaxy as a camera far outside it sees it (`Modules/Map/Render/GalaxyPicture`, over
   `vertex/fullscreen_ndc`), as light, for `fragment/map/galaxy_show` to add to the map: each pixel's ray
   through the galaxy's thin disc, whose stars and dust (`gen/galaxy`) stand at their own heights, and its
   core, a flattened ball of old stars. Dust hides what is behind it, blue first. Steps are fine near the
   plane, where the dust is, and long far off it; the look-up is as coarse as the pixel and the step are, so
   nothing shimmers as the view turns. */

in vec2 uv;

layout(location = 0) out vec4 outColor;

#group 2
uniform sampler2D galaxyDisc;
#group 2
uniform sampler2D galaxyField; // y: how high its clusters stand

const int STEPS = 160;

// The light of old stars (4300 K in the core, 5000 K in the disc), of young ones (13000 K), of hydrogen, red with
// a little blue; and how much of each colour dust takes.
#define CORE_LIGHT vec3(1.0, 0.67, 0.53)
#define OLD_LIGHT vec3(1.0, 0.72, 0.59)
#define YOUNG_LIGHT vec3(0.336, 0.744, 1.32)
#define HYDROGEN_LIGHT vec3(2.24, 0.52, 0.84)
#define DUST vec3(0.68, 1.0, 1.42)

float sech(float x) {
  float e = exp(-min(x, 20.0));
  return 2.0 * e / (1.0 + e * e);
}

void main() {
  outColor = vec4(0.0);
  vec2 ndc = uv * 2.0 - 1.0;
  vec3 dir = transpose(mat3(gView)) * normalize(vec3(ndc.x / gLens.x, ndc.y / gLens.y, -1.0));
  dir = vec3(dir.x, -dir.z, dir.y); // the map's y is the galaxy's height
  vec3 eye = gEye.xyz;

  // Where the ray is inside the galaxy's slab and its reach.
  float iz = 1.0 / (abs(dir.z) < 1e-5 ? 1e-5 : dir.z);
  float a = (-gThick.w - eye.z) * iz;
  float b = (gThick.w - eye.z) * iz;
  float A = max(dot(dir.xy, dir.xy), 1e-6);
  float B = dot(eye.xy, dir.xy);
  float D = B * B - A * (dot(eye.xy, eye.xy) - pow2(GALAXY_REACH * 0.985));
  if (D < 0.0) return;
  D = sqrt(D);
  float t = max(max(min(a, b), (-B - D) / A), 0.0);
  float end = min(max(a, b), (-B + D) / A);
  if (end <= t) return;

  float upright = max(abs(dir.z), 1e-4);
  float across = sqrt(A);
  float texel = 2.0 * GALAXY_REACH / float(textureSize(galaxyDisc, 0).x);
  vec3 light = vec3(0.0);
  vec3 through = vec3(1.0);
  for (int i = 0; i < STEPS; i++) {
    float h = abs(eye.z + dir.z * t);
    float dt = min((0.32 * h + 0.0026) / upright, (0.010 + 0.30 * h) / across);
    // The last step takes what is left.
    dt = i == STEPS - 1 ? end - t : min(max(dt, 0.0026), end - t);
    vec3 p = eye + dir * (t + 0.5 * dt);
    vec2 at = p.xy / (2.0 * GALAXY_REACH) + 0.5;
    float r2 = dot(p.xy, p.xy);
    float z = p.z;
    if (gClusters.z > 0.0) z -= textureLod(galaxyField, at, 0.0).y * gEye.w;
    z = abs(z);
    // Off the plane its light and dust are what the parts below them have in common.
    float seen = gLens.z * (t + dt) + 0.9 * z + 0.2 * dt * across;
    vec4 made = textureLod(galaxyDisc, at, max(log2(seen / texel), 0.0));
    // The disc grows thicker towards its rim, its old stars towards the core.
    float flare = 1.0 + 0.35 * smoothstep(0.4, 1.2, sqrt(r2));
    float oldH = gThick.x * flare * (1.0 + 1.1 * exp(-r2 / 0.05));
    float youngH = gThick.y * flare;
    float dustH = gThick.z * flare;
    vec3 glow = OLD_LIGHT * (made.x * pow2(sech(z / oldH)) * 0.5 / oldH)
      + (YOUNG_LIGHT * made.y + HYDROGEN_LIGHT * made.z) * (exp(-z / youngH) * 0.5 / youngH);
    float ball = length(vec2(sqrt(r2) / gCore.y, p.z / gCore.z));
    glow += CORE_LIGHT * (gCore.x * gBulge.x * exp(-gBulge.y * pow(ball + 0.02, gBulge.z)));
    vec3 pass = exp(-DUST * (made.w * pow2(sech(z / dustH)) * 0.5 / dustH * dt));
    light += through * glow * dt * (0.5 + 0.5 * pass);
    through *= pass;
    t += dt;
    if (t >= end - 1e-5 || max(through.r, through.g) < 0.004) break;
  }
  outColor = vec4(light, 0.0);
}
