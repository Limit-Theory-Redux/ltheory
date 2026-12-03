#include common

/* A galaxy system's point (`vertex/map/point`): `vQuad` is in core radii (the quad spans four). A hot
   white centre, the core in the system's colour, a soft halo, and the style's ring and marker. */

in vec2 vQuad;
flat in vec4 vColor;
flat in vec4 vRing;
flat in vec4 vMisc;

layout(location = 0) out vec4 outColor;

float band(float d, float width) {
  float w = fwidth(d) + 1e-4;
  return 1.0 - smoothstep(width, width + w * 1.5, abs(d));
}

void main() {
  vec2 q = vQuad;
  float r = length(q);
  float marker = vMisc.x;
  float pulse = vMisc.y;
  float time = vMisc.z;

  float core = 1.0 - smoothstep(0.7, 1.05, r);
  float halo = exp(-r * r * 0.6) * 0.5 + exp(-r * 1.1) * 0.16;
  float hot = (1.0 - smoothstep(0.0, 0.55, r)) * 0.55;
  vec3 col = vColor.rgb * (core * 0.95 + halo) + vec3(hot * core);

  // Binary and trinary stars: companions round the core.
  if (marker > 1.5 && marker < 3.5) {
    float n = marker < 2.5 ? 2.0 : 3.0;
    float a = atan(q.y, q.x) + time * 0.6;
    float sector = 6.2831853 / n;
    float am = mod(a + 0.5 * sector, sector) - 0.5 * sector;
    vec2 p = vec2(cos(am), sin(am)) * r - vec2(1.75, 0.0);
    col += vColor.rgb * (1.0 - smoothstep(0.32, 0.5, length(p))) * 0.9;
  }
  // A capital: a diamond round the core.
  if (marker > 0.5 && marker < 1.5) {
    float d = abs(q.x) + abs(q.y) - 2.0;
    col += mix(vColor.rgb, vec3(1.0), 0.35) * band(d, 0.11) * 1.1;
  }
  // Ruins: a broken ring.
  if (marker > 3.5 && marker < 4.5) {
    float a = atan(q.y, q.x);
    float gaps = step(0.0, sin(a * 4.0 + 0.6));
    col += vec3(0.85, 0.75, 0.6) * band(r - 2.1, 0.1) * gaps;
  }
  // The style's ring: contested, at war, selected...
  if (vRing.a > 0.0) {
    float throb = 1.0 + pulse * 0.6 * sin(time * 5.0);
    col += vRing.rgb * band(r - 2.7, 0.2) * vRing.a * throb;
    col += vRing.rgb * exp(-pow(r - 2.7, 2.0) * 4.0) * 0.25 * vRing.a;
  }
  outColor = vec4(col * vColor.a, 0.0);
}
