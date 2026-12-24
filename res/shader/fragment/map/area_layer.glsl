#include common
#include map_params

/* The areas' layer (`MapRenderer:drawAreas`) added to the map, over `vertex/fullscreen_ndc`. Where puffs
   pile up their light levels off instead of burning out to white: the brightest channel is bent towards
   its limit and the others keep their share of it, so an ore's colour can be read at any density. */

in vec2 uv;

layout(location = 0) out vec4 outColor;

#group 2
uniform sampler2D areaLayer;

const float AREA_LIMIT = 0.72;

void main() {
  vec3 c = texture(areaLayer, uv).rgb;
  float most = max(c.r, max(c.g, c.b));
  if (most < 0.001) discard;
  float level = AREA_LIMIT * (1.0 - exp(-most / AREA_LIMIT));
  // Faint slopes would show as steps on an 8 bit screen.
  float dither = fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
  outColor = vec4(max(c / most * level * mapFade.y + dither / 255.0, vec3(0.0)), 0.0);
}
