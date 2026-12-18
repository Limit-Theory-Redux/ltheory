#include fragment
#include color

// The last pass of the light-transport nebula (Nebula2): eases each texel's
// luminance above 70% of `maxBrightness` towards it, keeping its hue, so no
// cloud outshines the star or blooms across the screen.

#group 2
layout(std140) uniform Params {
    vec4 genLook;   // face data written by TexGen.Cube (must stay the first three members)
    vec4 genUp;
    vec4 genSize;   // x = face size in pixels
    float maxBrightness;
};
#group 3
uniform samplerCube src;

#include texcube

void main() {
  vec4 c = texture(src, cubeMapDir(uv));
  float knee = 0.7 * maxBrightness;
  float room = max(maxBrightness - knee, 1e-4);
  float l = lum(c.xyz);
  if (l > knee) c.xyz *= (knee + room * (1.0 - exp(-(l - knee) / room))) / l;
  outColor = c;
}
