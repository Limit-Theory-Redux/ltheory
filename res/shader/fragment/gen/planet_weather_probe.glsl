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
//   part 2:  x what the thickest mist lets through of the ground looked down on at 30 degrees, from 500 m up (the
//            texture's left) to 10 km
//   part 3:  x what it lets through of the sky from 2300 m up, from the horizon (the texture's left) to level
//   part 5:  x the depth of the snow its climate lays (metres), y its density, z the new snow its weather has left (mm
//            of water), w the share of level ground under both
//   part 4:  x what it lets through of clear, high land from within it, from 1 km off (the texture's left) to 40 km

#group 2
layout(std140) uniform Params {
  vec2 size;      // the texture's (texels)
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
  Weather w = weatherAt(n, 0.0, mu);
  if (part > 4.5) {
    PlanetClimate c = weatherClimate(n, 0.0);
    SnowPack pack = snowPack(c, 0.0);
    float fresh = snowFallen(n, c);
    SnowPack all = snowOnto(pack, fresh);
    outColor = vec4(pack.depth, pack.dense, fresh, snowCover(all.depth, all.dense, 0.01));
  } else if (part > 1.5) {
    float up = mix(500.0, 10000.0, at.x);
    w = Weather(0.0, 0.0, 0.0, 0.0, 0.0, 1.0);
    vec3 depth = hazeTo(w, w, up, 0.0, 2.0 * up);
    if (part > 3.5) {
      depth = hazeTo(w, Weather(0.0, 0.0, 0.0, 0.0, 0.0, 0.0), 3.0, 500.0, mix(1e3, 4e4, at.x));
    } else if (part > 2.5) {
      // The dip of the horizon from 2300 m up, and as far over it as the texture is wide.
      float rise = -sqrt(2.0 * 2300.0 / radiusM) * (1.0 - at.x);
      depth = hazeSky(w, w, 2300.0, rise, 2300.0 - 0.5 * rise * rise * radiusM, -rise * radiusM, radiusM);
    }
    outColor = vec4(weatherHaze(depth, vec3(1.0), vec3(1.0), vec3(1.0), 0.0).a);
  } else if (part < 0.5) {
    outColor = vec4(w.rain, w.snow, w.dust, w.mist);
  } else {
    PlanetClimate c = weatherClimate(n, 0.0);
    vec3 side = normalize(cross(n, vec3(0.3, 0.9, 0.2)));
    vec3 toStar = n * mu + side * sqrt(max(1.0 - mu * mu, 0.0));
    outColor = vec4(cloudCover(cloudPlace(n), w.amount), c.now, cloudsOver(n, toStar, mu, radiusM, 0.0).x, c.rain);
  }
}
