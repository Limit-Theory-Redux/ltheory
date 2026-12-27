#include common
#include view_block
#include vertex_base

/* A ship in a settings picture (`Render/PicturePreview`), seen by the picture's own camera: `shipMvp` takes
   the mesh's points to the picture's clip space, the three columns take its normals to the world. */

/* Varyings (no comment after a declaration: the shader adapter only reads lines that end in their
   semicolon): the normal in the world; which ship it is and its flat value; its paint; its accent; the
   direction to the star. */
out vec3 shipNormal;
flat out vec4 shipKind;
flat out vec4 shipPaint;
flat out vec4 shipAccent;
flat out vec4 shipStar;

#group 2
layout(std140) uniform Params {
  mat4 shipMvp;
  vec4 columnX;
  vec4 columnY;
  vec4 columnZ;
  vec4 kind;   // x: 1 near, 2 far off, 3 dark; y: the dark one's light
  vec4 paint;  // rgb
  vec4 accent; // rgb
  vec4 star;   // xyz: the direction to it, w: the sky's gain
};

void main() {
  VS_BEGIN
  shipNormal = columnX.xyz * vertex_normal.x + columnY.xyz * vertex_normal.y + columnZ.xyz * vertex_normal.z;
  shipKind = kind;
  shipPaint = paint;
  shipAccent = accent;
  shipStar = star;
  gl_Position = shipMvp * vec4(vertex_position, 1.0);
}
