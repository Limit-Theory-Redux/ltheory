#include fragment
#include gamma

/* A sky's cube map, kept in display gamma, as linear light: one that more light can be added to. */

#group 2
layout(std140) uniform Params {
  vec4 genLook;
  vec4 genUp;
  vec4 genSize;
};
#group 3
uniform samplerCube sky;

#include texcube

void main() {
  outColor = vec4(linear(textureLod(sky, cubeMapDir(uv), 0.0).rgb), 1.0);
}
