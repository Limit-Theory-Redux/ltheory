// The finished picture, fitted to the screen (include/screen_fit): the copy to the window while a fit is set.
#include fragment
#include screen_fit

#group 2
layout(std140) uniform Params {
    vec2 fit;
};
#group 3
uniform sampler2D src;

void main() {
  outColor = vec4(screenFit(texture(src, uv).rgb, fit), 1.0);
}
