#ifndef include_blackbody
#define include_blackbody

// A black body's colour by its temperature, as `Shared/Rendering/Blackbody.lua` gives it: the Planckian
// locus's chromaticity (Kang et al. 2002, 1667 to 25000 K; clamped beyond), in linear sRGB, its brightest
// channel 1. Below 1667 K it dims toward deep red, its green and blue gone first.
vec3 blackbody(float kelvin) {
  float k = clamp(kelvin, 1667.0, 25000.0);
  float k2 = k * k, k3 = k2 * k;
  float x = k <= 4000.0
    ? -0.2661239e9 / k3 - 0.2343589e6 / k2 + 0.8776956e3 / k + 0.179910
    : -3.0258469e9 / k3 + 2.1070379e6 / k2 + 0.2226347e3 / k + 0.240390;
  float x2 = x * x, x3 = x2 * x;
  float y = k <= 2222.0 ? -1.1063814 * x3 - 1.34811020 * x2 + 2.18555832 * x - 0.20219683
          : k <= 4000.0 ? -0.9549476 * x3 - 1.37418593 * x2 + 2.09137015 * x - 0.16748867
          : 3.0817580 * x3 - 5.87338670 * x2 + 3.75112997 * x - 0.37001483;
  vec3 XYZ = vec3(x / y, 1.0, (1.0 - x - y) / y);
  vec3 c = max(vec3(0.0), vec3(
    dot(vec3(3.2406, -1.5372, -0.4986), XYZ),
    dot(vec3(-0.9689, 1.8758, 0.0415), XYZ),
    dot(vec3(0.0557, -0.2040, 1.0570), XYZ)));
  c /= max(1e-6, max(c.r, max(c.g, c.b)));
  float t = clamp((kelvin - 500.0) / 1167.0, 0.0, 1.0);
  return kelvin < 1667.0 ? c * vec3(0.35 + 0.65 * t, t * t, t * t * t) : c;
}

#endif
