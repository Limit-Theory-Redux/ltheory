#include fragment
#include deferred
#include gamma
#include color
#include fog

const float kShimmer = 0.22;  // how much the brightest filaments swell and fade

// Slow light travelling through the gas, -1..1: three waves bent by each
// other. Every rate is a whole number of turns an hour, where shaderTime wraps
float shimmer(vec3 p) {
  float t = shaderTime * (2.0 * 3.14159265 / 3600.0);
  vec3 q = p * 7.0;
  q += 0.9 * sin(q.yzx * 1.3 + vec3(31.0, -23.0, 37.0) * t);
  q += 0.6 * sin(q.zxy * 2.1 + vec3(-53.0, 47.0, 41.0) * t);
  return sin(q.x + 97.0 * t) * sin(q.y - 71.0 * t) * 0.6 + 0.4 * sin(q.z * 1.7 + 113.0 * t);
}

void main() {
  vec3 V = normalize(vertPos);
  vec3 c = texture(envMap, V).xyz;

  // Only the filaments move: what stands out from the gas about it. The star
  // and its halo keep still
  float l = lum(c);
  float around = lum(textureLod(envMap, V, 5.0).xyz);
  float filament = smoothstep(0.0, 0.12, l - 0.8 * around) * (1.0 - smoothstep(0.5, 0.8, l));
  c *= 1.0 + kShimmer * filament * shimmer(V);

  gl_FragDepth = 1.0;

  setAlbedo(linear(c.xyz));
  setAlpha(1.0);
  setDepth();
  setNormal(-normalize(vertPos));
  setRoughness(0);
  setMaterial(Material_NoShade);
}
