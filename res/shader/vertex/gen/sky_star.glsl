// A star of the sky (`SkyStars`, the same mesh as vertex/sky_star) drawn into a face of a cube map: its spot a
// little wider than a texel, holding the light the star sends on a screen of any size.
#include common
#include view_block
#include vertex_base
#include math

#group 2
layout(std140) uniform Params {
  vec4 faceLook;    // the way the face looks
  vec4 faceUp;      // its up
  float faceSize;   // texels per side
  float brightness; // light of the faintest star, at 1080 lines and a 60 degree view
};
#group 3
uniform samplerCube through; // how much light comes through the sky's gas from behind it

// `starAt`: from the spot's middle, in its standard deviations
out vec3 starLight;
out vec2 starAt;

const float WIDTH = 0.7;  // the spot's standard deviation, texels
const float REACH = 3.0;  // how far out it is drawn, standard deviations

void main() {
  VS_BEGIN
  normal = vertNormal;
  pos = normalize(vertPos);
  // Texels a radian spans in the middle of the face, as lines of a screen with that scale
  float lines = 0.5 * faceSize / 935.0;
  vec3 light = vertNormal * (brightness * lines * lines / (2.0 * PI * WIDTH * WIDTH));
  bool before = dot(vertPos, vertPos) > 2.0;
  starLight = before ? light : light * textureLod(through, vertPos, 0.0).rgb;
  starAt = vertex_uv * REACH;

  // As include/texcube lays a face out
  vec3 right = normalize(cross(faceUp.xyz, faceLook.xyz));
  vec4 at = vec4(dot(pos, right), -dot(pos, faceUp.xyz), 0.0, dot(pos, faceLook.xyz));
  at.xy += starAt * (WIDTH * 2.0 / faceSize) * at.w;
  gl_Position = at.w > 0.0 ? at : vec4(0.0, 0.0, -2.0, 1.0);
}
