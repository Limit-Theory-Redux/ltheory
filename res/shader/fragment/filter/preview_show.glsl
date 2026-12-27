// A settings picture ready for the page (`Render/PicturePreview`): turned over, as the interface shows a render
// target's first row at the top.
#include fragment

#group 3
uniform sampler2D src;

void main() {
  outColor = vec4(texture(src, vec2(uv.x, 1.0 - uv.y)).rgb, 1.0);
}
