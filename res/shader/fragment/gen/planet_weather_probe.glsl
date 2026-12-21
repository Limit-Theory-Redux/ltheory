#include fragment
#include math
#include noise
#include planet_height
#include planet_climate
#include scattering2
#include planet_material
#include planet_weather

// A world's weather (include/planet_weather) over its whole globe at once, for its checks (Gen/PlanetWeatherTest):
// a texel a place, each for the same area (its height over the equator's plane even over the texture's height,
// its longitude over its width).
//   part 0:  x the rain (mm an hour), y the share of it that is snow, z the dust, w the mist
//   part 1:  x the clouds' cover, y the air's temperature (K), z the share of the star's light the clouds let
//            through, w the year's rain (mm)

#group 2
layout(std140) uniform Params {
  vec2 size;      // the texture's (texels)
  float time;     // the clouds' time (seconds)
  float mu;       // the sine of the star's elevation, everywhere the same
  float part;
  float radiusM;  // the planet's radius (metres)
};

void main() {
  vec2 at = gl_FragCoord.xy / size;
  float y = 1.0 - 2.0 * at.y;
  float a = 2.0 * PI * at.x;
  float r = sqrt(max(1.0 - y * y, 0.0));
  vec3 n = vec3(r * cos(a), y, r * sin(a));
  Weather w = weatherAt(n, time, 0.0, mu);
  if (part < 0.5) {
    outColor = vec4(w.rain, w.snow, w.dust, w.mist);
  } else {
    PlanetClimate c = weatherClimate(n, 0.0);
    vec3 side = normalize(cross(n, vec3(0.3, 0.9, 0.2)));
    vec3 toStar = n * mu + side * sqrt(max(1.0 - mu * mu, 0.0));
    outColor = vec4(cloudCover(w.field, w.amount), c.now, cloudsOver(n, toStar, mu, radiusM, 0.0, time).x, c.rain);
  }
}
