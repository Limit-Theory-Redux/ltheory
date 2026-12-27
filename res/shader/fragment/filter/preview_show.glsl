// A settings picture ready for the page (`Render/PicturePreview`): turned over, as the interface shows a render
// target's first row at the top, and fitted to the screen (include/screen_fit).
#include fragment
#include screen_fit

#group 2
layout(std140) uniform Params {
    vec2 fit;
};
#group 3
uniform sampler2D src;

void main() {
  outColor = vec4(screenFit(texture(src, vec2(uv.x, 1.0 - uv.y)).rgb, fit), 1.0);
}
