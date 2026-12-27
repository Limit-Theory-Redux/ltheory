#include common

/* A territory border in the volumes' texture (`vertex/map/territory_line`): its colour, and in alpha how
   much a wall stands there, falling off to both sides. Blended over the cells. */

in vec2 vLine;
in vec4 vColor;
flat in vec4 vStyle;
flat in vec2 vMeta;

layout(location = 0) out vec4 outColor;

void main() {
  outColor = vec4(vColor.rgb, 1.0 - smoothstep(0.2, 1.0, abs(vLine.x)));
}
