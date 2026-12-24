#include common

/* A puff of an area (`vertex/map/area`): a round falloff broken up by noise, the more the higher its
   detail (`vLook.x`); without detail it is an even blur. */

in vec2 vQuad;
flat in vec4 vColor;
flat in vec2 vLook;

layout(location = 0) out vec4 outColor;

float areaHash(vec2 p) {
  return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

float areaNoise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(areaHash(i), areaHash(i + vec2(1.0, 0.0)), f.x),
             mix(areaHash(i + vec2(0.0, 1.0)), areaHash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void main() {
  float r2 = dot(vQuad, vQuad);
  if (r2 >= 1.0) discard;
  float g = exp(-r2 * 3.0) * (1.0 - smoothstep(0.6, 1.0, r2));
  vec2 q = vQuad * 2.2 + vLook.y * 61.0;
  float n = 0.65 * areaNoise(q) + 0.35 * areaNoise(q * 2.3 + 7.0);
  g *= mix(1.0, 1.7 * smoothstep(0.25, 0.8, n), vLook.x);
  outColor = vec4(vColor.rgb * vColor.a * g, 0.0);
}
