// A piece of a settings picture (`Render/PicturePreview`), its pixels enlarged as they are.
#include fragment

#group 2
layout(std140) uniform Params {
    vec2 origin; // the piece's first texel
    float factor;
};
#group 3
uniform sampler2D src;

void main() {
  outColor = texelFetch(src, ivec2(origin + floor(gl_FragCoord.xy / factor)), 0);
}
