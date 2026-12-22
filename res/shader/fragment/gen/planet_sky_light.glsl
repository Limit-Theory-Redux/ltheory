#include fragment
#include math
#include scattering2

// The light a planet's sky casts on its level ground at sea level, by its star's height (`PlanetMaterials`'
// `skyLight`): a texel for each height, the sine of the star's elevation from 0 (on the horizon) to 1 (overhead)
// over the texture's width. The sky is its air as material/atmosphere draws it (include/scattering2's
// `atmosphereSpan`, its light `kPlanetAirSun`), seen from the ground in `kRings` x `kSpokes` directions spread
// as the cosine of their angle to the vertical, so their mean is the ground's irradiance over pi: the light a
// level Lambert surface of albedo 1 shows under the sky, in the units the star's own light gives a surface
// (material/planet: its albedo times 1.5 for the Sun), for a white star.
// After Bruneton and Neyret's ground irradiance (2008) and Hillaire's sky (2020), from the sky's single
// scattering and the share of light scattered more often that `kPlanetAirSun` adds to it.

#group 2
layout(std140) uniform Params {
  vec3 sky;        // its air's colour (`PlanetLook.sky`: Earth's 1, 1, 1)
  float haze;      // its dust and droplets
  float air;       // its air's thickness (0: none)
  float atmoScale; // its air's top, in its radii
  float width;     // the texture's texels
};

const int kRings = 6;
const int kSpokes = 12;

void main() {
  float mu = (gl_FragCoord.x - 0.5) / max(width - 1.0, 1.0);
  vec3 L = vec3(sqrt(max(1.0 - mu * mu, 0.0)), mu, 0.0);
  vec3 ro = vec3(0.0, 1.0 + 1e-4, 0.0);
  PlanetAir k = planetAir(1.0, atmoScale, sky, haze, air);
  vec3 sum = vec3(0.0);
  if (air > 0.0) {
    for (int i = 0; i < kRings; ++i) {
      // Rings even in the square of the sine of their angle to the vertical: spread as its cosine.
      float s2 = (float(i) + 0.5) / float(kRings);
      float sinT = sqrt(s2);
      float cosT = sqrt(1.0 - s2);
      for (int j = 0; j < kSpokes; ++j) {
        float phi = (float(j) + 0.5) / float(kSpokes) * 2.0 * PI;
        vec3 rd = vec3(sinT * cos(phi), cosT, sinT * sin(phi));
        vec3 trans;
        sum += atmosphereSpan(rd, ro, 1e30, L, kPlanetAirSun, 1.0, atmoScale, k.kRlh, k.kMie, k.dust,
                              k.shRlh, k.shMie, k.g, trans).xyz;
      }
    }
  }
  outColor = vec4(sum / float(kRings * kSpokes), 1.0);
}
