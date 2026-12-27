#include common
#include map_params

/* A territory's cell (`vertex/map/territory`): on the floor a muted wash of its colour, so a faction's
   space reads as a region on the plane under the stars, fading with distance as the grid does; into the
   volumes' texture its colour as it is. */

in vec3 vView;
flat in vec3 vCell;

layout(location = 0) out vec4 outColor;

void main() {
  if (mapShape.w > 0.5) {
    outColor = vec4(vCell, 0.0);
    return;
  }
  float depth = exp(-max(length(vView) - mapScale.x, 0.0) / (mapScale.x * 3.0));
  outColor = vec4(vCell * 0.1 * mapGrid.z * (0.45 + 0.55 * depth), 0.0);
}
