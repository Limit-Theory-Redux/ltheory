#include common
#include map_params

/* The map's field (`Modules/Map/Render/MapRenderer`, over `vertex/fullscreen_ndc`): a deep blue
   glow round the centre, dark at the edges, with faint scan lines and grain, so the hologram reads as
   light over a dark instrument. Opaque in the hologram view; over the rendered scene it fades out. */

in vec2 uv;

layout(location = 0) out vec4 outColor;

float hash(vec2 p) {
  return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void main() {
  vec2 px = uv * mapScreen.xy;
  vec2 c = uv - 0.5;
  c.x *= mapScreen.x * mapScreen.w;
  float r = length(c);
  // The docked screens' ground (Void), lit towards the centre in their hologram blue.
  vec3 deep = vec3(0.039, 0.055, 0.075) * 0.55;
  vec3 glow = mix(vec3(0.039, 0.055, 0.075), mapHolo(gl_FragCoord.xy), 0.07);
  vec3 col = mix(glow, deep, smoothstep(0.0, 0.85, r));
  col *= 1.0 - 0.55 * smoothstep(0.45, 1.05, r);
  float scan = 0.5 + 0.5 * sin(px.y * 3.14159 * 0.5 + mapOrigin.w * 0.8);
  col *= 0.93 + 0.07 * scan;
  col += (hash(floor(px) + fract(mapOrigin.w)) - 0.5) * 0.006;
  // Over the rendered scene it covers in the measure of the layer alpha; alone, all of it.
  outColor = vec4(col, mapFade.y);
}
