#include common
#include map_rock

/* A rock's mesh as a hologram, in the manner of the map's planets (`fragment/map/body`): lit from its
   star, bright where it is seen edge-on, with level lines round it once it is large. */

in vec3 vPos;
in vec3 vNormal;
in vec3 vObject;

layout(location = 0) out vec4 outColor;

void main() {
  vec3 n = normalize(vNormal);
  vec3 toEye = -normalize(vPos);
  float facing = clamp(abs(dot(n, toEye)), 0.0, 1.0);
  float lit = max(dot(n, normalize(rockLight.xyz)), 0.0);
  float rim = pow(1.0 - facing, 2.5);
  vec3 base = rockColor.rgb;
  float px = rockLook.x;
  // Level lines, in the rock's own axes: they turn with it and trace its shape.
  float level = vObject.y * 7.0;
  float w = fwidth(level) + 1e-5;
  float line = 1.0 - smoothstep(0.02, 0.02 + w * 1.5, abs(fract(level) - 0.5));
  line *= smoothstep(30.0, 90.0, px) * (1.0 - smoothstep(0.2, 0.6, w));
  float scan = 0.94 + 0.06 * sin(gl_FragCoord.y * 1.6 + rockLook.y * 3.0);
  vec3 col = base * (0.1 + 0.8 * lit) * scan + base * rim * 0.55 + mix(base, vec3(1.0), 0.3) * line * (0.05 + 0.12 * lit);
  outColor = vec4(col * rockColor.a, 1.0);
}
