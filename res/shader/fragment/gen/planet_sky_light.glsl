#include fragment
#include math
#include scattering2

// The light a planet's sky casts on its level ground, at its land's mean height, by its star's height
// (`PlanetMaterials`' `skyLight`): a texel for each of the star's heights, the sine of its elevation from 0 (on the
// horizon) to 1 (overhead) over the texture's width. The sky is its air as material/atmosphere draws it
// (include/scattering2's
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
  float relief;    // the height its terrain's mesh stands a unit of its map's at (its radii); 0: no terrain
  float ocean;     // its seas' share (0: a dry world, all of it land)
};

#group 3
uniform samplerCube surface;  // its surface's map (gen/planet): x the ground's height, 0.5 the sea's level

const int kRings = 6;
const int kSpokes = 12;
const int kGround = 128;

// The mean height of its land over the sea's level (its radii), from `kGround` places spread evenly over it.
float landUp() {
  if (relief <= 0.0) return 0.0;
  float level = max(log2(float(textureSize(surface, 0).x) / 16.0), 0.0);
  float sum = 0.0, land = 0.0;
  for (int i = 0; i < kGround; ++i) {
    float y = 1.0 - (2.0 * float(i) + 1.0) / float(kGround);
    float a = 2.39996323 * float(i);
    vec3 dir = vec3(sqrt(1.0 - y * y) * vec2(cos(a), sin(a)), y);
    float h = textureLod(surface, dir, level).x;
    float on = ocean > 0.0 ? step(0.5, h) : 1.0;
    sum += on * (h - 0.5);
    land += on;
  }
  return relief * sum / max(land, 1.0);
}

void main() {
  float mu = (gl_FragCoord.x - 0.5) / max(width - 1.0, 1.0);
  vec3 L = vec3(sqrt(max(1.0 - mu * mu, 0.0)), mu, 0.0);
  vec3 ro = vec3(0.0, 1.0 + landUp(), 0.0);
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
        sum += atmosphereSpan(rd, ro, 1e30, L, kPlanetAirSun, 0.0, atmoScale, k.kRlh, k.kMie, k.dust,
                              k.shRlh, k.shMie, k.g, trans).xyz;
      }
    }
  }
  outColor = vec4(sum / float(kRings * kSpokes), 1.0);
}
