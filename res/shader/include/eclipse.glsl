#ifndef include_eclipse
#define include_eclipse

/* -- Eclipses ------------------------------------------------------------------
   How much of the star's light reaches a point past the spheres that can
   shadow it (Eclipses.lua fills them into the draw block: xyz centre,
   camera-relative, w radius; w = 0 an empty slot). The edge is soft: a
   penumbra that widens with the distance behind the caster, as the star's
   disc would make it.

   Usage: #include eclipse, then eclipse(p, L, drawUser[i], ...)
----------------------------------------------------------------------------- */

// The star's apparent radius (radians) the penumbra follows
const float kStarAngle = 0.006;

float eclipseBy(vec3 p, vec3 L, vec4 caster) {
  if (caster.w <= 0.0) return 1.0;
  vec3 toC = caster.xyz - p;
  float t = dot(toC, L);
  if (t <= 0.0) return 1.0;
  float miss = length(toC - L * t);
  float soft = caster.w * 0.04 + t * kStarAngle;
  // Inside the umbra: a little light still wraps round (scattered, the
  // star's disc), so it is dark, not black
  return mix(0.06, 1.0, smoothstep(caster.w - soft, caster.w + soft, miss));
}

float eclipse(vec3 p, vec3 L, vec4 a, vec4 b, vec4 c) {
  return eclipseBy(p, L, a) * eclipseBy(p, L, b) * eclipseBy(p, L, c);
}

// The light let through a planet's ring on its way to `p` (planet centre
// `centre`): `plane` xyz the ring plane's normal, w its inner radius (0: no
// ring), `outer` its outer radius, `strength` how dark it is. The band is striped like the ring's own
// gaps, thinner at its edges. With the star near the ring's plane the band shrinks to a hair along the
// equator: there the star's disc blurs it away, and so does a pixel too wide to show it.
float ringShadow(vec3 p, vec3 L, vec3 centre, vec4 plane, float outer, float strength) {
  if (plane.w <= 0.0) return 1.0;
  float facing = dot(L, plane.xyz);
  float t = dot(centre - p, plane.xyz) / (abs(facing) < 1e-4 ? 1e-4 : facing);
  float r = length(p + L * t - centre);
  float u = (r - plane.w) / max(outer - plane.w, 1e-4);
  float foot = fwidth(u); // the band's share a pixel covers (before any branch: a derivative)
  if (t <= 0.0 || u <= 0.0 || u >= 1.0) return 1.0;
  float shown = smoothstep(kStarAngle, 5.0 * kStarAngle, abs(facing)) * (1.0 - smoothstep(0.1, 0.4, foot));
  float edges = smoothstep(0.0, 0.08, u) * smoothstep(1.0, 0.9, u);
  // The stripes blend into their mean before they are finer than a pixel
  float stripes = 0.55 + 0.45 * sin(u * 61.0) * sin(u * 17.0 + 1.3) * (1.0 - smoothstep(0.015, 0.05, foot));
  return 1.0 - 0.75 * strength * edges * stripes * shown;
}

#endif
