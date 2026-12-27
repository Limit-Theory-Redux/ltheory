// A star of the sky (paired with fragment/sky_star): a quad whose corners all share the star's direction
// (vertex_position, of length 1 for a star behind the sky's gas, longer for one before it), its light
// (vertex_normal, linear) and their own corner (vertex_uv, -1 to 1).
//
// A star has no size: its light falls on a spot a little wider than a pixel at any resolution. The spot's
// light is what the star sends, so on a finer picture it is smaller and brighter and the sky's stars add up
// to the same. The quad reaches as far as the spot's rim can still be seen: far for a bright star.
#include vertex
#include math

#group 2
layout(std140) uniform SkyStarParams {
  float brightness; // light of the faintest star, at 1080 lines and a 60 degree view
  vec4 bent;        // xyz the way to what bends the sky round it, w the cosine of how far off that: the stars
                    // nearer to it are drawn where they show (vertex/wormhole_star)
};
#group 3
uniform samplerCube through; // how much light comes through the sky's gas from behind it

// The light at the spot's middle, how far from it (pixels) and the spot's standard deviation (pixels)
out vec3 starLight;
out vec2 starAt;
out float starWidth;

const float WIDTH = 0.62;     // the least a spot can be without flickering as it crosses pixels
const float FAINTEST = 0.002; // light the quad may cut off

void main() {
  VS_BEGIN
  normal = vertNormal;
  pos = farPlane * normalize(vertPos);
  vec4 at = mProj * (mView * vec4(pos, 0.0));

  // Pixels a radian spans in the middle of the view
  float scale = 0.5 * ubo_viewport.w * mProj[1][1];
  float lines = scale / 935.0;
  starWidth = WIDTH * max(1.0, sqrt(lines));
  vec3 light = vertNormal * (brightness * lines * lines / (2.0 * PI * starWidth * starWidth));
  bool before = dot(vertPos, vertPos) > 2.0;
  starLight = before ? light : light * textureLod(through, vertPos, 0.0).rgb;

  float peak = max(starLight.r, max(starLight.g, starLight.b));
  float reach = 0.0;
  if (peak > FAINTEST) reach = starWidth * min(1.0 + sqrt(2.0 * log(peak / FAINTEST)) + 1.5 * sqrt(peak), 14.0);
  starAt = vertex_uv * reach;
  at.xy += starAt * (2.0 / ubo_viewport.zw) * at.w;
  bool isBent = dot(normalize(vertPos), bent.xyz) > bent.w;
  gl_Position = at.w > 0.0 && reach > 0.0 && !isBent ? sceneBackdrop(at) : vec4(0.0, 0.0, -2.0, 1.0);
}
