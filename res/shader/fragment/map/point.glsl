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

  float core = 1.0 - smoothstep(0.65, 1.0, r);
  // The halo weakens where many systems crowd the screen (vMisc.w), so they never add up to white.
  float halo = (exp(-r * r * 0.7) * 0.3 + exp(-r * 1.2) * 0.08) * vMisc.w;
  float hot = (1.0 - smoothstep(0.0, 0.5, r)) * 0.22;
  vec3 col = vColor.rgb * (core * 0.85 + halo) + vColor.rgb * hot * core + vec3(hot * core * 0.5);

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
    float d = abs(q.x) + abs(q.y) - 1.8;
    col += vColor.rgb * band(d, 0.07) * (0.45 + 0.4 * vMisc.w);
  }
  // Ruins: a broken ring.
  if (marker > 3.5 && marker < 4.5) {
    float a = atan(q.y, q.x);
    float gaps = step(0.0, sin(a * 4.0 + 0.6));
    col += vColor.rgb * band(r - 1.9, 0.06) * gaps * (0.3 + 0.3 * vMisc.w);
  }
  // The style's ring: contested, at war, selected...
  if (vRing.a > 0.0) {
    float throb = 1.0 + pulse * 0.6 * sin(time * 5.0);
    float ringA = vRing.a * (0.4 + 0.6 * vMisc.w) * throb;
    col += vRing.rgb * band(r - 2.3, 0.1) * ringA * 0.8;
    float dr = r - 2.3;
    col += vRing.rgb * exp(-dr * dr * 6.0) * 0.12 * ringA;
  }
  outColor = vec4(col * vColor.a, 0.0);
}
