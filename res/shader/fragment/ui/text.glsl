#include fragment
#include imm

#define color imm_color

/* The glyph atlas: one R8 page per font, gamma 1/1.8 coverage in red. */
#group 3
uniform sampler2D glyph;

void main() {
  /* The alpha blend multiplies by alpha again, so the coverage counts twice
     (the look of the glyphs), but how opaque the text is only once: faded
     text fades like everything beside it. */
  float cover = sqrt(texture(glyph, uv).r);
  vec3 c = color.xyz;
  outColor = cover * vec4(c, color.w);
}
