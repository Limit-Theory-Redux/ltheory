#include common
#include map_params

/* The front of the switch between the Map and Command (`MapRenderer`, over `vertex/fullscreen_ndc`,
   drawn only while it sweeps): a bright ring out from the screen's centre in the palette it brings,
   trailing a band of scan lines that re-lays the hologram behind it. Additive. */

in vec2 uv;

layout(location = 0) out vec4 outColor;

void main() {
  vec2 px = gl_FragCoord.xy;
  float front = mapSweepFront(px);
  vec3 col = mix(MAP_CYAN, MAP_AMBER, mapSweep.z);
  float d = length(px - 0.5 * mapScreen.xy);
  // Scan lines in the band behind the front, rolling with it.
  float band = mapSweep.w * (1.0 - smoothstep(0.0, mapSweep.y * 6.0, mapSweep.x - d)) * step(d, mapSweep.x);
  float scan = 0.5 + 0.5 * sin((px.y + mapSweep.x) * 1.5708);
  vec3 lit = col * (front * 0.8 + band * scan * 0.05) + vec3(1.0) * front * front * 0.2;
  outColor = vec4(lit, 0.0);
}
