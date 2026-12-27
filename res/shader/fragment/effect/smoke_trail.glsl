#include fragment
#include math
#include lattice_noise
#include glow_capsule

// A piece of the dust a missile's motor leaves (vertex/billboard/smoke_trail): uv.x across it. It
// glows where it is new; every grain flies straight on, so the trail widens evenly and thins, and its
// streaks and knots keep their places in it. Lit by the star: brightest seen
// against it, as fine dust scatters light onward. Drawn premultiplied in the alpha pass: it adds its
// light and hides what is behind it by its coverage.

flat in vec3 vEmber;
in vec4 vFog;
// 0 new .. 1 gone
in float vAge;
// along the trail, in noise cells
in float vCell;
// how far behind the missile, in the lengths the trail comes in over
in float vNew;
// how much of the trail is left, 0 where it began
in float vLeft;
// along the piece as seen from the eye, from its newer edge
in float vRun;
// how far it reaches past its newer end and past its older one, its length as seen, and how much smoke lies on
// the ray for its slant
flat in vec4 vSpan;

void main() {
  float age = saturate(vAge);
  float x = uv.x;
  // Where a piece reaches past an end the next one does too: it gives way to that one, their sum the same.
  float here = smoothstep(0.0, 2.0 * vSpan.x, vRun)
             - smoothstep(0.0, 2.0 * vSpan.y, vRun - vSpan.x - vSpan.z + vSpan.y);
  // Nothing at its sides, at the missile, where it began and where it is old.
  float body = exp(-1.9 * x * x) * saturate(1.0 - x * x) * saturate(here) * vSpan.w * smoothstep(0.0, 1.0, vNew)
             * smoothstep(0.0, 1.0, vLeft)
             * (1.0 - age) / (1.0 + 4.0 * age);
  if (body < 0.004) discard;

  // Knots from the motor's unevenness, drawn out along the trail.
  float knots = valueNoise3(ivec3(0), vec3(vCell * 0.6, x * 2.2, 0.5), 11u) * 0.55
              + valueNoise3(ivec3(0), vec3(vCell * 1.3, x * 5.5, 7.5), 29u) * 0.45;
  float density = body * smoothstep(0.1, 0.8, knots + 0.2);

  vec3 ember = glowHot(vEmber, 0.5) * exp(-age * 12.0) * 1.6;
  // Forward scattering (Henyey-Greenstein, g = 0.5, 1 where it scatters evenly).
  float toStar = dot(normalize(pos - eye), starDir);
  float onward = 0.75 * inversesqrt(pow3(1.25 - toStar));
  vec3 smoke = vec3(0.075, 0.072, 0.07) * (0.35 + ubo_starLight.xyz * 0.45 * onward);

  vec4 layer = vec4((ember + smoke) * density, saturate(density * 0.45));
  outColor = vec4(layer.rgb * vFog.a + vFog.rgb * layer.a, layer.a);
}
