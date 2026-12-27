#include fragment

/* A star's spot on a face of a sky's cube map (vertex/gen/sky_star), in linear light. */

in vec3 starLight;
in vec2 starAt;

void main() {
  outColor = vec4(starLight * exp(-0.5 * dot(starAt, starAt)), 1.0);
}
