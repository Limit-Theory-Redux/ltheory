#include fragment
#include math
#include draw_block
#include thermal_glow
#include rock_spray

// The vapour and dust that stream out of rock where a strong laser meets it (include/rock_spray), on a
// camera-facing quad (vertex/billboard/quad_draw, its middle a little out along the plume); additive.
//
// Vapour let go at a point of a surface thins with the square of the way it has come and leaves mostly
// square to the surface, as the cosine to the fourth power here. What a ray meets of it is then known
// exactly: at the angle f round the spot, in the plane of the ray and the spot, the cosine is
// k cos(f - g), and the integral of its fourth power over the ray has a closed form.

// The fog in front of the plume (rgb the light it adds, a how much shows through).
flat in vec4 vFog;

// The integral of cos^4 from 0 to x.
float cos4(float x) { return 0.375 * x + 0.25 * sin(2.0 * x) + 0.03125 * sin(4.0 * x); }

void main() {
  vec3 rd = normalize(pos - eye);
  vec3 to = spot - eye;
  // The ray's closest place to the spot, from the spot.
  vec3 near = rd * dot(to, rd) - to;
  float melt = dropWidth * 5.0;
  float away = sqrt(dot(near, near) + melt * melt);

  float a = dot(near, outward) / away;
  float b = dot(rd, outward);
  float k = a * a + b * b;
  float g = atan(b, a);
  float low = max(-0.5 * PI, g - 0.5 * PI);
  float high = min(0.5 * PI, g + 0.5 * PI);
  float met = k * k * max(cos4(high - g) - cos4(low - g), 0.0);

  // It streams: denser and thinner shells run out along it, in threads that keep their way.
  float r = away / plumeReach;
  float flow = max(onFor - away / (fastest * 1.6), 0.0);
  vec3 dir = near / away;
  float threads = 0.72 + 0.28 * sin(dir.x * 13.0 + seed) * sin(dir.y * 11.0 - seed * 1.7) * sin(dir.z * 12.0 + 2.0);
  float shells = 0.55 + 0.45 * bout(flow);
  // The last of it leaves when the laser does.
  float gone = offFor < 0.0 ? 1.0 : smoothstep(offFor * 1.6 * fastest * 0.7, offFor * 1.6 * fastest, away);
  float begun = 1.0 - smoothstep(onFor * 1.6 * fastest * 0.7, onFor * 1.6 * fastest + melt, away);
  float gas = met * melt / away * exp(-2.2 * r) * threads * shells * gone * begun;

  // Glowing where it leaves the melt, cooled to dust in the star's light a few widths out.
  float kelvin = hottest * pow(melt / away, 0.22);
  vec3 dust = ubo_starLight.xyz * vec3(1.0, 0.86, 0.70) * 0.35;
  vec3 light = (thermalGlow(kelvin) * 4.5 + dust) * gas;
  float edge = 1.0 - smoothstep(0.7, 1.0, length(uv));
  outColor = vec4(light * (edge * brightness * vFog.a), 0.0);
}
