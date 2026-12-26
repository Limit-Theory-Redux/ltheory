// A star of the sky (vertex/sky_star): its spot, and round a bright one the faint skirt that every lens
// and eye spreads its light into.
#include fragment
#include deferred
#include gamma
#include space_fog

in vec3 starLight;
in vec2 starAt;
in float starWidth;

void main() {
  float r2 = dot(starAt, starAt) / (starWidth * starWidth);
  float rim = dot(uv, uv);
  float spot = exp(-0.5 * r2) + 0.004 * pow(1.0 + 0.25 * r2, -1.5) * (1.0 - smoothstep(0.5, 1.0, rim));
  // Seen through the haze over the backdrop
  setAlbedo(starLight * (spot * (1.0 - 0.9 * spaceSkyHaze)));
  setAlpha(1.0);
}
