#version 330

// The source upside down: an image the GPU keeps with its first row at the
// bottom, turned for a file that starts at the top (RenderCoreSystem:saveHiResShot).

#group 3
uniform sampler2D src;

in vec2 uv;
out vec4 outColor;

void main() {
  outColor = texture(src, vec2(uv.x, 1.0 - uv.y));
}
