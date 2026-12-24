#include fragment
#include fog
#include math

// A blast's solid pieces (vertex/billboard/blast_pieces): a soft line, brightest where the piece is
// now, its light added to the picture.

flat in vec3 vShine;

void main() {
  float across = exp(-pow2(1.8 * uv.y));
  float along = mix(1.0, 0.15, uv.x);
  outColor = vec4(applyFogLight(vShine * (across * along), pos), 0.0);
  FRAGMENT_CORRECT_DEPTH;
}
