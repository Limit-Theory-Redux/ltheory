#include fragment
#include gamma
#include math
#include sky_lod
#include space_fog
#include fog

/* -- A natural wormhole, over the lit picture --------------------------------------
   (`NaturalWormholeSystem`) Its throat is a ball: the whole sky of the other system in it, that way round which a
   crystal ball shows, what lies behind the eye crowded along its edge. Round it our own sky is bent, the more the
   nearer to it, and shows once more mirrored inside the ring where what lies straight behind it is
   drawn out to a circle.
   Nothing is added: bending moves light, it makes none. The throat of one the eye comes close to is long: the
   other sky shrinks into the middle and repeats in rings round that, which close round the eye as a tunnel's walls.

   Both skies are read from their maps, each as coarsely as a pixel sees it, along the way it is pressed together in
   several places; the stars are points and drawn apart (vertex/wormhole_star). What stands nearer than the ball
   is left where it is. A planet or a ship behind it that a bent ray leads to is read from the picture. */

in vec3 worldDir;

#group 3
uniform sampler2D texDepth;
uniform sampler2D texScene;  // the picture so far
uniform sampler2D texGas;    // light/wormhole_veil
uniform sampler2D texDetail; // light/fog_detail, as light/composite takes it
uniform sampler3D fogNoise;  // gen/fog_noise
uniform samplerCube texFar;  // the other system's sky
uniform sampler2D texRays;   // light/wormhole_rays

#include wormhole_rays

const float kMostSpread = 2.4;

float sceneAt(vec2 at) {
  float d = texture(texDepth, at).x;
  return d <= 0.0 ? farPlane : d;
}

bool isSky(float dist) { return dist >= 0.5 * farPlane; }

// The gas here, from the texels round it (at a share of the resolution) at about `depth`: those before the ball
// (`isIn`) or those beside it, as it hides the gas behind it. `dx`, `dy`: how the ray `d` moves from pixel to pixel.
vec4 gasHere(bool isIn, vec3 d, vec3 dx, vec3 dy, float depth) {
  ivec2 size = textureSize(texGas, 0), dsize = textureSize(texDepth, 0);
  vec2 p = uv * vec2(size);
  ivec2 middle = ivec2(floor(p));
  vec2 f = p - vec2(middle) - 0.5;
  vec4 sum = vec4(0.0);
  float all = 0.0;
  for (int k = 0; k < 9; ++k) {
    ivec2 o = ivec2(k % 3, k / 3) - 1;
    ivec2 px = clamp(middle + o, ivec2(0), size - 1);
    float there = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(px) + 0.5) / vec2(size), dsize), 0).x);
    vec2 off = vec2(o) - f;
    vec2 away = abs(off);
    vec2 b = mix(0.5 * pow2(1.5 - min(away, vec2(1.5))), 0.75 - away * away, step(away, vec2(0.5)));
    float w = b.x * b.y + 1e-3;
    w /= 1.0 + 64.0 * abs(there - depth) / min(there, depth);
    vec2 pixels = off * vec2(dsize) / vec2(size);
    if ((ballMiss(d + dx * pixels.x + dy * pixels.y) < 1.0) != isIn) w *= 1e-3;
    sum += w * texelFetch(texGas, px, 0);
    all += w;
  }
  return sum / all;
}

// What the texels of `texDetail` round `at` hold that lie at about `depth`.
vec4 detailHere(vec2 at, float depth) {
  ivec2 size = textureSize(texDetail, 0), dsize = textureSize(texDepth, 0);
  vec2 p = at * vec2(size);
  ivec2 middle = ivec2(floor(p));
  vec2 f = p - vec2(middle) - 0.5;
  vec4 sum = vec4(0.0);
  float all = 0.0;
  for (int k = 0; k < 9; ++k) {
    ivec2 o = ivec2(k % 3, k / 3) - 1;
    ivec2 px = clamp(middle + o, ivec2(0), size - 1);
    float there = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(px) + 0.5) / vec2(size), dsize), 0).x);
    vec2 away = abs(vec2(o) - f);
    vec2 b = mix(0.5 * pow2(1.5 - min(away, vec2(1.5))), 0.75 - away * away, step(away, vec2(0.5)));
    float w = b.x * b.y + 1e-3;
    w /= 1.0 + 64.0 * abs(there - depth) / min(there, depth);
    sum += w * texelFetch(texDetail, px, 0);
    all += w;
  }
  return sum / all;
}

// Our own sky the way `d`, seen as coarsely as `foot` (radians), under what lies before the backdrop here (as
// light/composite).
vec3 ownSky(vec3 d, float foot, vec4 detail) {
  float texel = 1.5708 / float(textureSize(envMap, 0).x);
  vec3 sky = skyBrightness * linear(textureLod(envMap, d, max(skyLod(0.0), log2(max(foot / texel, 1.0)))).rgb);
  sky = mix(sky, spaceBackdropHaze(d), spaceSkyHaze);
  sky = sky * pow(vec3(max(detail.a, 1e-5)), vec3(0.75, 1.0, 1.32))
      + max(fogAt(uv, fogGridFar).rgb + detail.rgb, vec3(0.0));
  return max(mix(vec3(dot(sky, vec3(0.2126, 0.7152, 0.0722))), sky, 1.25), vec3(0.0));
}

// Where the way `d` is on the screen, its edge for a way beside it; z whether it is ahead.
vec3 screenOf(vec3 d) {
  vec4 clip = mProj * vec4(mat3(mView) * d, 1.0);
  return vec3(clamp(0.5 + 0.5 * clip.xy / max(clip.w, 1e-6), 0.002, 0.998), clip.w > 1e-6 ? 1.0 : 0.0);
}

// The other sky through the ball, the ray having swept `phi`: `spread` and `across` are what a pixel sees of it
// along the plane of the ray and across that (radians).
vec3 farSky(vec3 toC, vec3 e, float phi, float spread, float across) {
  float texel = 1.5708 / float(textureSize(texFar, 0).x);
  spread = min(spread, kMostSpread);
  float lod = log2(max(max(across, 0.25 * spread) / texel, 1.0));
  vec3 sum = vec3(0.0);
  for (int i = 0; i < 4; ++i) {
    float a = phi + spread * (float(i) - 1.5) * 0.25;
    sum += linear(textureLod(texFar, toC * cos(a) - e * sin(a), lod).rgb);
  }
  vec3 c = 0.25 * sum * (skyBrightness * drawUser[5].y);
  c = max(mix(vec3(dot(c, vec3(0.2126, 0.7152, 0.0722))), c, 1.25), vec3(0.0));
  // The mist the tunnel is full of.
  return mix(c, vec3(0.03, 0.045, 0.13), drawUser[5].z);
}

void main() {
  vec3 dx = dFdx(worldDir), dy = dFdy(worldDir);
  vec3 V = normalize(worldDir), C = nwMiddle;
  float away = length(C), scene = sceneAt(uv);
  vec3 picture = texture(texScene, uv).rgb;
  outColor = vec4(picture, 1.0);
  vec3 toC = C / max(away, 1e-9);
  float facing = dot(V, toC);
  vec3 side = V - toC * facing;
  float sine = length(side);
  float miss = facing > 0.0 ? away * sine : away;
  if (miss > 4.3 * nwRadius && (facing <= 0.0 || nwAway * sine > nwReach)) return;

  vec3 c = picture;
  float inside = 0.0;
  if (facing > 0.0 && nwSize > 0.0) {
    vec3 e = side / max(sine, 1e-7);
    float b = nwAway * sine;
    vec3 n = b < 1.0 ? e * b - toC * sqrt(1.0 - b * b) : e;
    b /= 1.0 + ballWobble(n) * (1.0 - smoothstep(1.0, 0.6 * nwReach, b));
    // A pixel's width there.
    float px = max(nwAway * nwPixel * facing, 1e-6);
    inside = 1.0 - smoothstep(1.0 - 0.75 * px, 1.0 + 0.75 * px, b);
    // How far off the ball's surface is.
    float surface = away - nwRadius * nwSize * sqrt(max(1.0 - b * b, 0.0));
    if (inside > 0.0 && scene > surface) {
      float at = min(b, 1.0 - 1e-6);
      float phi = sweptThrough(at);
      float spread = abs(sweptThrough(min(at + 0.5 * px, 1.0 - 1e-6)) - sweptThrough(max(at - 0.5 * px, 0.0)));
      // Waves run through the picture of one in trouble.
      if (nwTrouble > 0.0) {
        vec4 wave = textureLod(fogNoise, n * 0.30 + vec3(-0.021, 0.017, 0.013) * nwSeconds + nwSeed * 0.31, 0.0);
        phi += nwTrouble * 0.9 * (wave.x - 0.5) * smoothstep(0.0, 0.3, b);
      }
      vec3 through = farSky(toC, e, phi, spread, nwPixel * abs(sin(phi)) / max(sine, 1e-5));
      c = mix(c, through, inside);
    }
    if (inside < 1.0 && b < nwReach && scene > away) {
      float at = max(b, 1.0 + 1e-6);
      float phi = PI - asin(min(at / nwAway, 1.0)) + turnedPast(at);
      vec3 d = -toC * cos(phi) + e * sin(phi);
      vec3 there = screenOf(d);
      float stands = drawUser[5].w > 0.5 && there.z > 0.5 ? sceneAt(there.xy) : farPlane;
      vec3 bent;
      if (stands > away && !isSky(stands)) {
        bent = texture(texScene, there.xy).rgb;
      } else if (drawUser[5].w < 0.5 && !isSky(scene)) {
        // Without the picture bent, what isn't sky stays.
        bent = picture;
      } else {
        float turned = turnedPast(at) - turnedPast(at + px);
        bent = ownSky(d, nwPixel + abs(turned), detailHere(uv, fogDepthOf(farPlane)));
      }
      // Turned too little to see further out: the picture itself, so its edge never shows.
      bent = mix(picture, bent, 1.0 - smoothstep(0.75 * nwReach, 0.97 * nwReach, b));
      c = mix(bent, c, inside);
    }
  }
  float depth = fogDepthOf(scene);
  vec4 gas = gasHere(inside > 0.5, worldDir, dx, dy, depth);
  if (inside > 0.0 && inside < 1.0) {
    vec4 other = gasHere(inside <= 0.5, worldDir, dx, dy, depth);
    gas = mix(gas, other, inside > 0.5 ? 1.0 - inside : inside);
  }
  outColor.rgb = mix(picture, c * gas.a + gas.rgb, drawUser[5].x);
}
