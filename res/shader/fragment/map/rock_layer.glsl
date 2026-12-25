#include common
#include map_params

/* The rocks' layer (`MapRenderer:drawRocks`) added to the map, over `vertex/fullscreen_ndc`. The layer
   has one sample a pixel; four taps half a pixel apart soften the rocks' outlines. */

in vec2 uv;

layout(location = 0) out vec4 outColor;

#group 2
uniform sampler2D rockLayer;

void main() {
  vec2 h = 0.5 * mapScreen.zw;
  vec3 c = texture(rockLayer, uv + vec2(h.x, h.y)).rgb + texture(rockLayer, uv + vec2(-h.x, h.y)).rgb
    + texture(rockLayer, uv + vec2(h.x, -h.y)).rgb + texture(rockLayer, uv + vec2(-h.x, -h.y)).rgb;
  outColor = vec4(c * 0.25 * mapFade.y, 0.0);
}
