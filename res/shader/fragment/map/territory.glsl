#include common
#include map_params

/* The territory floor (over `vertex/map/grid`, the galaxy's plane): each territory a muted wash of its
   colour, a bright line where two meet or one runs out (`territory_edge`), so a faction's space reads
   as a region on the plane under the stars. Fades with distance as the grid does. */

in vec2 vPlane;
in vec3 vView;

layout(location = 0) out vec4 outColor;

#group 2
uniform sampler2D territory;

void main() {
  vec2 uv = vec2(0.5 + vPlane.x / (2.0 * mapScale.w), 0.5 - vPlane.y / (2.0 * mapScale.w));
  if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) discard;
  vec4 c = texture(territory, uv);
  vec3 fill = c.rgb * 0.1 * (1.0 - c.a);
  vec3 line = c.rgb * c.a * 0.6;
  float dist = length(vView);
  float depth = exp(-max(dist - mapScale.x, 0.0) / (mapScale.x * 3.0));
  outColor = vec4((fill + line) * mapGrid.z * (0.45 + 0.55 * depth), 0.0);
}
