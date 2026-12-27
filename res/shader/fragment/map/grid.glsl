#include common
#include map_params

/* Rings and spokes round the grid's centre, at a spacing of a power of ten that follows the zoom:
   the finer decade fades out as the coarser one takes over (`mapGrid.y`), so the grid looks the same
   at every scale. Fades with distance from the eye past the focus and towards the grid's edge.
   Zoomed in, the quad lies far from the grid's centre (`mapAnchor.xy`): a pixel's distance from the
   centre is then worked out as the quad's middle's plus what lies past it, and the pattern from the
   phase at the middle (`mapPhase`), so float never holds more than the view's own size. */

in vec2 vPlane;
in vec3 vView;

layout(location = 0) out vec4 outColor;

/* The ring line at `f` spacings from the centre (less whole spacings). */
float rings(float f) {
  float w = fwidth(f) + 1e-6;
  float line = 1.0 - smoothstep(0.0, w * 1.3, abs(fract(f - 0.5) - 0.5));
  // Lines finer than a pixel apart vanish instead of shimmering.
  return line * (1.0 - smoothstep(0.25, 0.6, w));
}

void main() {
  vec2 mid = mapAnchor.xy;
  float al = length(mid);
  vec2 p = mid + vPlane;
  float r = length(p);
  // The pixel's distance less the quad's middle's, without the loss of a difference of two large ones.
  float past = al > 0.0 ? dot(2.0 * mid + vPlane, vPlane) / (r + al) : r;
  float s = mapGrid.x;
  float k = mapGrid.y;
  float fine = rings(mapPhase.x + past / s) * (1.0 - k);
  float coarse = rings(mapPhase.y + past / (s * 10.0));
  float major = rings(mapPhase.z + past / (s * 50.0)) * 0.6;

  // With the grid's centre outside the quad, the angle is taken from the quad's middle's.
  float turns = al > mapScale.w
    ? mapPhase.w + atan(mid.x * vPlane.y - mid.y * vPlane.x, dot(mid, p)) * (12.0 / 3.14159265)
    : atan(p.y, p.x) * (12.0 / 3.14159265);
  float tw = fwidth(turns) + 1e-6;
  float spoke = 1.0 - smoothstep(0.0, tw * 1.2, abs(fract(turns - 0.5) - 0.5));
  spoke *= smoothstep(s * 2.0, s * 8.0, r) * (1.0 - smoothstep(0.3, 0.8, tw));

  float dist = length(vView);
  float depth = exp(-max(dist - mapScale.x, 0.0) / (mapScale.x * 2.5));
  float edge = 1.0 - smoothstep(0.55, 1.0, r / mapAnchor.w);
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
    // Past the disc's rim.
    float over = past + mapAnchor.z;
    float inside = 1.0 - smoothstep(-0.03 * R, 0.0, over);
    float fw = fwidth(over) + 1e-9 * R;
    float rim = 1.0 - smoothstep(0.0, fw * 1.5, abs(over));
    lit *= 1.8;
    lit += col * (inside * (0.02 + 0.05 * k * k) + rim * 0.3) * mapGrid.z * depth;
  }
  outColor = vec4(lit, 0.0);
}
