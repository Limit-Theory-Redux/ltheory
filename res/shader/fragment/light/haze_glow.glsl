#include fragment
#include space_fog

/* -- A light's glow in the haze -------------------------------------------------------------
   What the haze round a blast or an engine scatters of its light toward the eye: the light at
   each point of the view ray (falling with the square of the distance, to nothing at its
   reach) times the haze there, up to the surface behind. Steps lie at equal angles as seen
   from the light, so a few find the bright part of any ray. The haze is torn by the same
   noise as its banks, in cells of the light's own size: fixed in space, seen as the light
   comes and goes. Added over the picture, one quad per light (vertex/point_light).
----------------------------------------------------------------------------- */

in vec3 worldOrigin;
in vec3 worldDir;
// its place against the eye, its reach
flat in vec4 vLight;
// its light, and its core's size as a share of its reach
flat in vec4 vLightColor;

#group 2
layout(std140) uniform Params {
  vec4 origin;    // xyz where the eye sits in the noise, in cells; w a cell's size
};
#group 3
uniform sampler2D texDepth;
uniform sampler3D fogNoise;   // fragment/gen/fog_noise

#include volume

const int STEPS = 7;

void main() {
  vec3 V = normalize(worldDir);
  float depth = texture(texDepth, uv).x;
  float R = vLight.w;
  // The ray's part inside the light's reach, from where it comes closest to it
  float middle = dot(vLight.xyz, V);
  float D2 = dot(vLight.xyz, vLight.xyz) - middle * middle;
  float half2 = R * R - D2;
  if (half2 <= 0.0) discard;
  float t0 = max(middle - sqrt(half2), 0.0), t1 = middle + sqrt(half2);
  if (depth > 0.0 && depth < 0.5 * farPlane) t1 = min(t1, depth);
  if (t1 <= t0) discard;

  float core = vLightColor.a * R;
  float D = sqrt(max(D2, 0.0) + core * core);
  float from = atan((t0 - middle) / D), to = atan((t1 - middle) / D);
  float jitter = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
  float sum = 0.0;
  for (int i = 0; i < STEPS; i++) {
    float t = middle + D * tan(mix(from, to, (float(i) + jitter) / float(STEPS)));
    vec3 p = V * t;
    float r2 = dot(p - vLight.xyz, p - vLight.xyz) / (R * R);
    float edge = max(1.0 - r2, 0.0);
    vec3 q = origin.xyz + p / origin.w;
    float cells = origin.w * 2.2 / R;
    // A whole power of two of the noise's cells, so that it stays where it lies
    float f = exp2(floor(log2(max(cells, 1.0))));
    vec4 n = noiseAt(q * f, 0.02 * R * f / origin.w);
    vec4 m = noiseAt(q * f * 4.0 + 1.3 * (n.rga - 0.5), 0.02 * R * f * 4.0 / origin.w);
    float gas = exp(3.2 * (n.r - 0.5) + 2.2 * (m.g - 0.42) + 1.4 * (m.r - 0.5));
    sum += edge * edge * edge * edge * gas;
  }
  // dt = (t^2 + D^2) / D over the angle: the square falls out of the light's own
  float glow = sum * (to - from) / float(STEPS) * R / D;
  outColor = vec4(vLightColor.rgb * (glow * spaceHaze * spaceHazeThrough(length(vLight.xyz))), 1.0);
}
