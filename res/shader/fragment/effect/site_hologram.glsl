#include fragment
#include fog
#include math
#include draw_block

/* -- A station being built ------------------------------------------------------------
   The hologram of the station a site becomes (ConstructionRenderSystem), on its hull's mesh
   (vertex/wvp): its silhouette lit, thin scan lines running along its longest axis, and grid
   lines across it. The part built so far, from one end of that axis on, is bright and warm; the rest
   is faint and cold; a band of light marks where the work is. Alpha blended: a hull has many faces
   behind each other, and blended they never add up to more than the colour itself.
   drawUser[0]: x the share built (0 to 1), y the hull's radius (mesh units), z seconds (wrapped),
                w strength
   drawUser[1]: xyz the hull's longest axis in the world, over its scale, w where the hull starts on it,
                from the eye (mesh units); the same for its moving parts, which turn against it
   drawUser[2]: x how long the hull is on it
----------------------------------------------------------------------------- */

#define share (drawUser[0].x)
#define radius (drawUser[0].y)
#define time (drawUser[0].z)
#define strength (drawUser[0].w)
#define axis (drawUser[1].xyz)
#define start (drawUser[1].w)
#define extent (drawUser[2].x)

// The colours of what is planned and of what is built, and how many grid lines cross the radius.
#define PLANNED vec3(0.25, 0.65, 1.0)
#define BUILT vec3(1.0, 0.72, 0.35)
#define LINES 24.0
// How bright the light is, but for the band where the work is.
#define GLOW 0.45

in vec3 objPos;

// A soft line at each whole number of `x`, `w` wide, gone where it would be finer than a pixel.
float lineAt(float x, float w) {
  float d = abs(fract(x - 0.5) - 0.5);
  float px = fwidth(x);
  return (1.0 - smoothstep(w, w + px, d)) * (1.0 - smoothstep(0.25, 0.7, px));
}

void main() {
  vec3 p = objPos / max(radius, 1e-6);
  float along = (dot(pos, axis) - start) / max(extent, 1e-6);
  float rim = 1.0 - abs(dot(normalize(normal), normalize(-pos)));
  float edge = pow(rim, 3.0);
  float grid = max(lineAt(p.z * LINES, 0.04), max(lineAt(p.x * LINES, 0.03), lineAt(p.y * LINES, 0.03)));
  float scan = 0.85 + 0.15 * sin(along * 180.0 - time * 5.0);
  float built = step(along, share);
  float front = exp(-abs(along - share) * 60.0) * step(0.001, share) * step(share, 0.999);
  float cover = mix(0.015 + 0.20 * edge + 0.14 * grid, 0.10 + 0.40 * edge + 0.35 * grid, built) * scan;
  float band = front * (0.8 + 0.2 * sin(time * 11.0));
  vec3 c = mix(mix(PLANNED, BUILT, built) * GLOW, BUILT, band);
  outColor = vec4(applyFog(c, pos), clamp(max(cover, band) * strength, 0.0, 1.0));
}
