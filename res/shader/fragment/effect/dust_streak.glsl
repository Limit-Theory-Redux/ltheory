// Space dust streaks (SpaceDustEntity, paired with vertex/dust_streak.glsl):
// a soft line (soft across and at both ends, like the old LT dust flecks),
// brightest where the speck is now and dimmer towards where it was, in the
// layer's colour, added to the picture. Under the travel drive (`travelTint`)
// each speck takes its own colour of the drive's light (include/travel_palette)
// and a hot head, so the dust streams past as the ship's sheath does.
#include fragment
#include fog
#include math
#include travel_palette

#include draw_block

#define dustColor (drawUser[3].xyz)
#define travelTint (drawUser[5].w)

// x how bright the speck is here, y its own 0..1
in vec2 speck;

void main() {
  float across = exp(-pow2(1.1 * uv.y));
  float ends = smoothstep(0.0, 0.15, uv.x) * smoothstep(1.0, 0.6, uv.x);
  float tailDim = mix(1.0, 0.35, uv.x);
  vec3 color = dustColor;
  if (travelTint > 0.0) {
    float head = exp(-uv.x * 10.0);
    vec3 own = travelColor(speck.y) * (0.55 + 1.6 * head);
    color = mix(color, own, travelTint);
    tailDim = mix(tailDim, mix(1.0, 0.3, uv.x), travelTint);
  }
  outColor = vec4(applyFogLight(color * (speck.x * across * ends * tailDim), pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
