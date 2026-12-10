#version 330

// The Panini projection (Shared/Helpers/PaniniProjection.lua): each pixel of the screen shows the
// point of the rendered (rectilinear) frame its direction lands on, so the sides of a wide view
// are drawn in instead of stretched. The same sums as `PaniniProjection.toFrame`.

in vec2 uv;
out vec4 outColor;

#group 2
layout(std140) uniform Params {
    vec2 extents;   // the rendered frame's half extents: tan(half its horizontal, vertical angle)
    float distance; // the cylinder's eye distance behind its axis, 0 to 1
    float scale;    // the screen's extent over the frame's (the crop), at most 1
};
#group 3
uniform sampler2D src;

void main() {
  vec2 view = (2.0 * uv - 1.0) * extents * scale;
  float viewDist = 1.0 + distance;
  float hyp = view.x * view.x + viewDist * viewDist;
  float isect = view.x * distance;
  float cylMinusD = (-isect * view.x + viewDist * sqrt(hyp - isect * isect)) / hyp;
  vec2 frame = view * ((cylMinusD + distance) / viewDist / cylMinusD) / extents;
  outColor = texture(src, frame * 0.5 + 0.5);
}
