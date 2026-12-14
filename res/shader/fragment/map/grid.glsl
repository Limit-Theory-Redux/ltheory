#include common
#include map_params

/* Rings and spokes round the grid's centre, at a spacing of a power of ten that follows the zoom:
   the finer decade fades out as the coarser one takes over (`mapGrid.y`), so the grid looks the same
   at every scale. Fades with distance from the eye past the focus and towards the grid's edge. */

in vec2 vPlane;
in vec3 vView;

layout(location = 0) out vec4 outColor;

float rings(float r, float spacing) {
  float f = r / spacing;
  float w = fwidth(f) + 1e-6;
  float line = 1.0 - smoothstep(0.0, w * 1.3, abs(fract(f - 0.5) - 0.5));
  // Lines finer than a pixel apart vanish instead of shimmering.
  return line * (1.0 - smoothstep(0.25, 0.6, w));
}

void main() {
  float r = length(vPlane);
  float s = mapGrid.x;
  float k = mapGrid.y;
  float fine = rings(r, s) * (1.0 - k);
  float coarse = rings(r, s * 10.0);
  float major = rings(r, s * 50.0) * 0.6;

  float turns = atan(vPlane.y, vPlane.x) / 6.2831853 * 24.0;
  float tw = fwidth(turns) + 1e-6;
  float spoke = 1.0 - smoothstep(0.0, tw * 1.2, abs(fract(turns - 0.5) - 0.5));
  spoke *= smoothstep(s * 2.0, s * 8.0, r) * (1.0 - smoothstep(0.3, 0.8, tw));

  float dist = length(vView);
  float depth = exp(-max(dist - mapScale.x, 0.0) / (mapScale.x * 2.5));
  float edge = 1.0 - smoothstep(0.55, 1.0, r / mapScale.w);
  float centre = exp(-r / (s * 30.0)) * 0.35;

  float a = (fine * 0.55 + coarse * 0.9 + major + spoke * 0.22 + centre * 0.25) * depth * edge * mapGrid.z;
  // The Map's cyan or Command's amber, as the sweep has passed.
  vec3 col = mapHolo(gl_FragCoord.xy);
  vec3 lit = col * a * 0.24;
  // A system's plane (mapCenter.w, its radius): a lit disc, brighter towards its rim, and the rim,
  // so the plane the orbits lie in reads as a surface.
  float R = mapCenter.w;
  if (R > 0.0) {
    float k = r / R;
    float inside = 1.0 - smoothstep(0.97, 1.0, k);
    float fw = fwidth(k) + 1e-6;
    float rim = 1.0 - smoothstep(0.0, fw * 1.5, abs(k - 1.0));
    lit *= 1.8;
    lit += col * (inside * (0.02 + 0.05 * k * k) + rim * 0.3) * mapGrid.z * depth;
  }
  outColor = vec4(lit, 0.0);
}
