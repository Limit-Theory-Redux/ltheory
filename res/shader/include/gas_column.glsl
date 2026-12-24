#ifndef include_gas_column
#define include_gas_column

/* -- A widening jet of gas along a pixel's ray -------------------------------------
   Where a ray from the eye runs through a cone cut short at both ends (a plume, a jet
   of fire: in empty space gas flies on straight from its nozzle, so its jet widens
   evenly), and how to sample it there: the samples crowd where the ray passes nearest
   the axis (evenly in angle as seen from the axis, "equiangular"), where the gas is
   densest, so a handful do for what even steps need several times as many for.

   Usage: #include gas_column
     GasRay g;
     if (!gasRay(a, axis, len, start, end, d, n, g)) discard;
       a      the jet's start against the eye, axis its unit direction, len its length,
              start and end its radius there, d the pixel's unit ray, n the samples
     float ds, s = gasSample(g, float(i) + jitter, ds);
       the i-th sample's distance from the eye, near to far, and the length of ray it
       stands for
----------------------------------------------------------------------------- */

struct GasRay {
  float mid;     // where the ray passes nearest the axis
  float spread;  // how far from there half the samples lie
  float a0;      // the first sample's angle
  float da;      // the angle between two
};

bool gasRay(vec3 a, vec3 axis, float len, float start, float end, vec3 d, float n, out GasRay g) {
  g.mid = 0.0;
  g.spread = 1.0;
  g.a0 = 0.0;
  g.da = 0.0;
  // Between its ends.
  float c = dot(d, axis);
  float aa = dot(a, axis);
  float slope = abs(c) > 1e-5 ? 1.0 / c : 1e9;
  float e0 = aa * slope, e1 = (aa + len) * slope;
  float s0 = max(min(e0, e1), 0.0), s1 = max(e0, e1);
  if (s1 <= s0) return false;
  // Within its side: off the axis by less than `start + widening * along`, a quadratic in the ray's length.
  float widening = (end - start) / len;
  vec3 dq = d - axis * c;
  vec3 oq = axis * aa - a;
  float qa = max(dot(dq, dq), 1e-6);
  float base = start - widening * aa;
  float a2 = qa - widening * widening * c * c;
  float b2 = dot(oq, dq) - widening * c * base;
  float c2 = dot(oq, oq) - base * base;
  if (abs(a2) < 1e-7) a2 = 1e-7;
  float inside = b2 * b2 - a2 * c2;
  if (inside <= 0.0) return false;
  float root = sqrt(inside);
  float r0 = (-b2 - root) / a2, r1 = (-b2 + root) / a2;
  if (a2 > 0.0) {
    s0 = max(s0, r0);
    s1 = min(s1, r1);
  } else if (c > 0.0) {
    // Flatter than its side is: it enters the jet once and leaves by its far end, or the other way round.
    s0 = max(s0, max(r0, r1));
  } else {
    s1 = min(s1, min(r0, r1));
  }
  if (s1 <= s0) return false;
  float nearest = -dot(oq, dq) / qa;
  float off2 = max(dot(oq, oq) - qa * nearest * nearest, 0.0);
  g.mid = clamp(nearest, s0, s1);
  float width = max(start + widening * (g.mid * c - aa), start);
  g.spread = sqrt(max(off2, width * width * 0.0225) / qa);
  g.a0 = atan((s0 - g.mid) / g.spread);
  g.da = (atan((s1 - g.mid) / g.spread) - g.a0) / n;
  return true;
}

float gasSample(GasRay g, float i, out float ds) {
  float u = tan(g.a0 + i * g.da);
  ds = g.spread * (1.0 + u * u) * g.da;
  return g.mid + g.spread * u;
}

#endif
