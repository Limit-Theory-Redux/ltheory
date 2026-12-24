#include common

/* A zone of an area (`vertex/map/area`) as a hologram: a see-through body, both its faces an even fill,
   with a thin bright line along its outline and where it starts and ends. Soft (`vLook.y`), it has no hard
   outline: its fill runs out towards it. Lines are as wide in pixels at any distance.
   `vLook`: edge, softness, a line at the start, at the end. `vRound`: how much of the fill gathers towards
   the outline, so that a body alone on the screen reads as round. */

in vec3 vPlace;
in vec3 vNormal;
in float vAlong;
in float vFill;
flat in vec3 vColor;
flat in vec4 vLook;
flat in float vRound;

layout(location = 0) out vec4 outColor;

void main() {
  float facing = abs(dot(normalize(vNormal), normalize(vPlace)));
  // Next to an outline a body turns away as the square root of the distance to it: this is that, in pixels.
  float px = 0.5 * facing / max(fwidth(facing), 1e-5);
  float inside = smoothstep(0.0, 1.0, px);
  float outline = inside * (1.0 - smoothstep(1.0, 2.2, px));
  float along = max(fwidth(vAlong), 1e-6);
  float ends = vLook.z * (1.0 - smoothstep(0.7, 1.8, vAlong / along))
    + vLook.w * (1.0 - smoothstep(0.7, 1.8, (1.0 - vAlong) / along));
  float body = mix(inside, 1.4 * smoothstep(0.05, 0.95, facing), vLook.y);
  float rim = 1.0 - facing;
  body *= mix(1.0, 0.45 + 1.8 * rim * rim, vRound);
  vec3 line = mix(vColor, vec3(1.0), 0.25);
  outColor = vec4(vColor * vFill * body + line * vLook.x * (outline + 0.5 * ends * inside), 0.0);
}
