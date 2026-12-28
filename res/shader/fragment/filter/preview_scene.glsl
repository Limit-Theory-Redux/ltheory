// A settings picture's scene (`Render/PicturePreview`), as the light it holds: the sky with the haze over it, a
// star, and the ships drawn before (`src`, alpha saying which), the far one sunk into the haze.
#include fragment
#include space_fog

#group 2
layout(std140) uniform Params {
    vec3 forward;
    vec3 right;   // to the picture's right edge, per unit forward
    vec3 up;      // to its top edge
    vec4 sky;     // x: what the sky's light is times, y: the haze's strength, z: the far ship's distance
    vec4 star;    // xy: its place in the picture, z: its radius against the picture's height, w: width over height
    vec4 clear;   // xy: the middle of the patch of clear space, zw: its radius and the width of its edge
};
#group 3
uniform sampler2D src;

const vec3 starShine = vec3(28.0, 24.0, 18.0);
const vec3 starLight = vec3(1.5, 1.4, 1.2); // what it lights the haze with

void main() {
  vec4 ship = texelFetch(src, ivec2(gl_FragCoord.xy), 0);
  vec2 q = uv * 2.0 - 1.0;
  vec3 dir = normalize(forward + q.x * right + q.y * up);
  float gain = sky.x, haze = sky.y;
  vec3 toStar = normalize(forward + (star.x * 2.0 - 1.0) * right + (star.y * 2.0 - 1.0) * up);
  vec3 veil = spaceVeil(dir, gain) + spaceFogGlowLight(dir, toStar, starLight);
  if (ship.a > 0.5) {
    vec3 c = ship.rgb;
    if (ship.a > 1.5 && ship.a < 2.5) {
      float through = max(exp(-haze * (spaceFogBaseDensity * sky.z + spaceNearDepth(sky.z))), 1.0 - spaceFogMaxAt(haze));
      c = c * through + veil * (1.0 - through);
    }
    outColor = vec4(c, 1.0);
    return;
  }
  vec3 c = gain * linear(texture(envMap, dir).xyz);
  c = mix(c, veil, spaceFogMaxAt(haze));
  // Clear space round the dark ship, so it is seen against black.
  vec2 away = (uv - clear.xy) * vec2(star.w, 1.0);
  c *= smoothstep(clear.z, clear.z + clear.w, length(away));
  float d = length((uv - star.xy) * vec2(star.w, 1.0)) / star.z;
  c += starShine * (1.0 - smoothstep(0.8, 1.0, d));
  outColor = vec4(c, 1.0);
}
