/* -- A drop of rain, a flake of snow or a grain of dust round the eye (vertex/weather_fall) ----------------
   `vertNormal` its light, `vertPos` x how much it covers, y 1 for a round flake; soft at its edges. Its light
   times its cover, then its cover (pre-multiplied alpha).
----------------------------------------------------------------------------- */

#include fragment
#include math

void main() {
  float soft = vertPos.y > 0.5 ? 1.0 - smoothstep(0.3, 1.0, length(uv))
                               : (1.0 - uv.x * uv.x) * (1.0 - smoothstep(0.5, 1.0, abs(uv.y)));
  float a = vertPos.x * soft;
  outColor = vec4(vertNormal * a, a);
  FRAGMENT_CORRECT_DEPTH;
}
