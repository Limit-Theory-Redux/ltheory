#include fragment
#include math

/* -- How light runs round a natural wormhole ---------------------------------------
   One row of rays that go through its throat and one of rays that come past, from where the eye is
   (include/wormhole_rays, which reads it). Outside the throat a place `s` from its end lies on a ball of the radius
   1 + rise(s); a ray that passes the middle at b sweeps the angle b / (r sqrt(r^2 - b^2)) a unit of its way.

   Every sum starts where the ray is nearest the middle, where that has its peak, with steps as fine as the square
   of how far along they are; both ends of a throat are alike. How far a ball rises above the nearest one is worked
   out as the difference of two small numbers, not of two radii: near the edge it would round away. */

#group 2
layout(std140) uniform RayParams {
  vec4 rays; // x how far off the eye is (radii), y the same along the way out from the throat's end,
             // z the bending width's M, w the throat's length
  vec4 reach; // x how far out light is bent (radii)
};

const int kSteps = 96;
const float kScale = 0.6;

// How far the ball `s` out of the throat's end is above the throat.
float rise(float s) {
  float x = 2.0 * s / (PI * rays.z);
  if (x < 0.2) return rays.z * x * x * (0.5 - x * x * (1.0 / 12.0 - x * x / 30.0));
  return rays.z * (x * atan(x) - 0.5 * log(1.0 + x * x));
}

// Where it has risen by `h`.
float riseTo(float h) {
  float lo = 0.0, hi = h + 4.0 * rays.z + 2.0 * sqrt(h * rays.z) + 0.01;
  for (int i = 0; i < 40; ++i) {
    float m = 0.5 * (lo + hi);
    if (rise(m) > h) hi = m; else lo = m;
  }
  return 0.5 * (lo + hi);
}

// The angle swept from `s0` on to `s1` (< 0: to far out), at b = 1 + over.
float swept(float over, float s0, float s1) {
  float b = 1.0 + over, from = rise(s0);
  float most = s1 < 0.0 ? 1.0 : sqrt(max(s1 - s0, 0.0) / kScale);
  if (s1 >= 0.0) most = most / (1.0 + most);
  float sum = 0.0;
  for (int i = 0; i < kSteps; ++i) {
    float t = most * (float(i) + 0.5) / float(kSteps), k = 1.0 - t;
    float s = s0 + kScale * t * t / (k * k);
    float ds = kScale * 2.0 * t / (k * k * k) * most / float(kSteps);
    // Above the ball where the ray is nearest: the throat's own for one that goes through.
    float above = over > 0.0 ? rise(s) - from : rise(s) - over;
    float r = 1.0 + rise(s);
    sum += b / (r * sqrt(max(above * (r + b), 1e-12))) * ds;
  }
  return sum;
}

void main() {
  float u = gl_FragCoord.x / 512.0;
  float value;
  if (gl_FragCoord.y < 1.0) {
    float under = pow2(1.0 - u);
    float b = 1.0 - under;
    value = swept(-under, 0.0, rays.y) + swept(-under, 0.0, -1.0) + rays.w * b / sqrt(max(under * (1.0 + b), 1e-12));
  } else {
    float over = (reach.x - 1.0) * u * u;
    float b = 1.0 + over, s = riseTo(over);
    float all = swept(over, s, max(rays.y, s)) + swept(over, s, -1.0);
    // Turned by so much more than the straight way; none where the bent sky meets the one that isn't.
    value = (all - (PI - asin(min(b / rays.x, 1.0)))) * (1.0 - smoothstep(0.35, 1.0, u * u));
  }
  outColor = vec4(value, 0.0, 0.0, 1.0);
}
