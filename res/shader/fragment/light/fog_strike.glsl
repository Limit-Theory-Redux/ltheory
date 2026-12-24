#include fragment
#include fog

/* -- A discharge's light on a storm's gas -----------------------------------------------
   The light the discharge that flashes now sends toward the eye from the gas round it,
   dimmed by the gas before it; light/fog_strike_apply adds it to the picture. Drawn only
   while one flashes.

   It is apart from light/fog_detail, whose grain light/fog_detail_resolve evens out over
   the frames: a flash is over within a few. Blended with them it would lag, and as it
   fades what is left of it would be held to the brightest of one frame's grain, whose
   pattern would show. So its steps have no jitter.

   outColor: rgb the light
----------------------------------------------------------------------------- */

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec4 grid;              // x this pass's pixels down
    // The ion storms' gas (include/storm_gas)
    vec4 stormPos[4];
    vec4 stormX[4];
    vec4 stormY[4];
    vec4 stormZ[4];
    vec4 stormSeed[4];
    vec4 stormLook[4];
    // The discharge (include/strike)
    vec4 strikePath[6];
    vec4 strikeLook;
    vec4 strikeTint;        // rgb its light on the gas, w the storm's extinction per unit of density
};

#group 3
uniform sampler2D texDepth;   // linear depth
uniform sampler3D fogNoise;   // fragment/gen/fog_noise

#group 1
uniform sampler3D stormGas;   // fragment/gen/storm

#include storm_gas
#include strike

// The storm's optical depth along the ray, read once per piece of the span at its middle. From an eye
// inside the storm the pieces lengthen with the square of their count.
const int PIECES = 16;
float pieceDepth[PIECES + 1];   // up to where each ends
float spanLength;
bool fromEye;

float pieceEnd(float i) {
  float x = i / float(PIECES);
  return spanLength * (fromEye ? x * x : x);
}

void readDepth(int k, vec3 V, float t0) {
  float unit = stormPos[k].w;
  pieceDepth[0] = 0.0;
  for (int i = 0; i < PIECES; i++) {
    float dt = pieceEnd(float(i) + 1.0) - pieceEnd(float(i));
    float d = stormBaked(k, stormLocal(k, V * (t0 + pieceEnd(float(i) + 0.5))), dt / unit).x;
    pieceDepth[i + 1] = pieceDepth[i] + stormSigma(k, d) * dt;
  }
}

// How much of the light from t past the span's start the gas before it lets through.
float through(float t) {
  float x = clamp(t / spanLength, 0.0, 1.0);
  if (fromEye) x = sqrt(x);
  int i = min(int(x * float(PIECES)), PIECES - 1);
  float a = pieceEnd(float(i)), b = pieceEnd(float(i) + 1.0);
  return exp(-mix(pieceDepth[i], pieceDepth[i + 1], clamp((t - a) / max(b - a, 1e-12), 0.0, 1.0)));
}

/* The light along V between t0 and t1, in the storm's unit: FLASH_STEPS steps at equal angles seen from the channel
   where the ray passes it, so they lie closest together where the light is strongest, and spread out over as much
   of the ray as the channel runs along. Each reads the gas once, as wide as it is long, so the steps don't show,
   and the light twice, as that changes faster. After readDepth. */
const int FLASH_STEPS = 24;
const float FLASH_LEAST = 3e-4;   // less light than this, against about 16 at the channel, is left out
float strikeLight(int k, vec3 V, float t0, float t1, float pixel) {
  float reach = strikeLook.y, unit = stormPos[k].w;
  // Where the ray passes the channel, how near (in reaches) and over how much of the ray: its stretches' nearest
  // points, the nearer and brighter counting for more
  float sum = 0.0, middle = 0.0, near = 0.0, square = 0.0;
  for (int i = 0; i < 5; i++) {
    vec3 a = strikePath[i].xyz, d = strikePath[i + 1].xyz - a;
    float dd = max(dot(d, d), 1e-12), dv = dot(d, V), av = dot(a, V);
    float s = clamp((dv * av - dot(a, d)) / max(dd - dv * dv, 1e-3 * dd), 0.0, 1.0);
    float t = clamp(av + s * dv, t0, t1);
    s = clamp((t * dv - dot(a, d)) / dd, 0.0, 1.0);
    float b = length(a + d * s - V * t) / reach;
    float w = mix(strikePath[i].w, strikePath[i + 1].w, s) * exp(-b) / (b * b + 0.0625);
    sum += w;
    middle += w * (t - t0);
    square += w * (t - t0) * (t - t0);
    near += w * b;
  }
  if (sum <= FLASH_LEAST) return 0.0;
  middle /= sum;
  near /= sum;
  float along = max(square / sum - middle * middle, 0.0);
  middle += t0;
  float D = sqrt((near * near + 0.0625) * reach * reach + along);
  float from = atan((t0 - middle) / D), to = atan((t1 - middle) / D);
  float light = 0.0;
  float last = t0;
  for (int i = 0; i < FLASH_STEPS; i++) {
    float end = i == FLASH_STEPS - 1 ? t1
              : clamp(middle + D * tan(mix(from, to, float(i + 1) / float(FLASH_STEPS))), last, t1);
    float t = middle + D * tan(mix(from, to, (float(i) + 0.5) / float(FLASH_STEPS)));
    float dt = end - last;
    float flash = 0.5 * (strikeAt(V * (last + 0.25 * dt), 0.5 * dt) + strikeAt(V * (last + 0.75 * dt), 0.5 * dt));
    last = end;
    if (flash <= FLASH_LEAST) continue;
    vec3 u = stormLocal(k, V * t);
    float across = max(t * pixel, 0.5 * dt) / unit;
    float d = stormSoft(k, u, across).x;
    if (d <= 1e-4) continue;
    d *= stormFine(k, u, across);
    light += through(t - t0) * d * flash * stormThroughHaze(t) * dt;
  }
  return light / unit;
}

void main() {
  vec3 V = normalize(worldDir);
  float depth = texelFetch(texDepth, fogDepthPixel(uv, textureSize(texDepth, 0)), 0).x;
  bool backdrop = depth <= 0.0 || depth >= 0.5 * farPlane;
  outColor = vec4(0.0);

  int k = int(strikeLook.x);
  if (k < 0) return;
  vec3 d = vec3(dot(V, stormX[k].xyz), dot(V, stormY[k].xyz), dot(V, stormZ[k].xyz));
  vec2 span = withBox(vec2(1e30, -1e30), stormLocal(k, vec3(0.0)), d,
                      vec3(stormX[k].w, stormY[k].w, stormZ[k].w), stormPos[k].w);
  float t0 = max(span.x, 0.0);
  float t1 = backdrop ? span.y : min(span.y, depth);
  if (t1 <= t0) return;
  spanLength = t1 - t0;
  fromEye = t0 <= 0.0;
  readDepth(k, V, t0);

  // What stands in front of the storm hides it
  float hazeT = max(exp(-spaceFogDensity * t0), 1.0 - spaceFogMax);
  float front = clamp(fogAt(uv, t0).a / hazeT, 0.0, 1.0);
  float pixel = 2.0 / (grid.x * mProj[1][1]);
  outColor = vec4(strikeTint.rgb * (strikeLight(k, V, t0, t1, pixel) * front), 1.0);
}
