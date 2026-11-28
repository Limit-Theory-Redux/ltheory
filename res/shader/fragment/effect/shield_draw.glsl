#include fragment
#include math
#include draw_block

// A shield bubble lit by hits, on a sphere mesh stretched round a hull (vertex/wvp): a faint rim
// brighter toward the edges, a hot spot where each recent hit struck and a ring spreading from it,
// all fading out a moment after the last hit. Drawn additively.
//   drawUser[0]: rgb colour, w overall strength (0 .. 1, falls after the last hit)
//   drawUser[1]: xyz the bubble's centre (camera-relative), w unused
//   drawUser[2..5]: a hit each: xyz direction from the centre (the mesh's axes), w seconds since (>= 1: none)

#define color (drawUser[0].xyz)
#define strength (drawUser[0].w)
#define center (drawUser[1].xyz)

void main() {
  vec3 N = normalize(pos - center);
  vec3 V = normalize(eye - pos);
  float rim = pow(1.0 - abs(dot(N, V)), 3.0);
  vec3 local = normalize(vertPos);
  float glow = rim * 0.15;
  for (int k = 0; k < 4; k++) {
    vec4 hit = drawUser[2 + k];
    float age = hit.w;
    if (age < 1.0) {
      float angle = acos(clamp(dot(local, normalize(hit.xyz)), -1.0, 1.0));
      float fade = 1.0 - age;
      float spot = exp(-angle * angle / 0.04) * fade * fade;
      float front = age * 2.2;
      float ring = exp(-pow((angle - front) / 0.12, 2.0)) * fade;
      glow += spot * 2.5 + ring * 1.2;
    }
  }
  outColor = vec4(color * glow * strength * 0.6, 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
