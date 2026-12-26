#include common
#include view_block
#include vertex_base
#include lensflare_params

/* The lens flare's quad (as fullscreen_ndc), with the share of the light's disc that what the scene has drawn leaves:
   read from the scene's depth here, at the quad's corners, so it costs the same however large the screen is. */

#group 3
uniform sampler2D sceneDepth;  // each pixel's distance from the eye, 0 where nothing was drawn

flat out float sunShare;

const int kSamples = 64;
const float kGoldenAngle = 2.39996323;
const float kLeastTexels = 3.0;  // a smaller disc is read as this large, so an edge crosses it step by step

// Samples spread evenly over the disc; one off the screen counts as open.
float openShare() {
  ivec2 size = textureSize(sceneDepth, 0);
  vec2 middle = depthAt * vec2(size);
  float reach = max(depthRadius * float(size.y), kLeastTexels);
  float open = 0.0;
  for (int k = 0; k < kSamples; ++k) {
    float r = reach * sqrt((float(k) + 0.5) / float(kSamples)), a = float(k) * kGoldenAngle;
    ivec2 texel = ivec2(floor(middle + r * vec2(cos(a), sin(a))));
    float d = 0.0;
    if (texel.x >= 0 && texel.y >= 0 && texel.x < size.x && texel.y < size.y) d = texelFetch(sceneDepth, texel, 0).x;
    open += d > 0.0 && d < depthLimit ? 0.0 : 1.0;
  }
  return open / float(kSamples);
}

void main() {
  uv = vertex_uv.xy;
  pos = vertex_position.xyz;
  gl_Position = vec4(2.0 * vertex_position.xy - 1.0, 0.0, 1.0);
  // The smaller of what the depth leaves and what the planets and moons do (`visible`, applied already): each may
  // have the other's cover in it.
  sunShare = depthTest > 0.5 ? min(openShare() / max(visible, 1e-4), 1.0) : 1.0;
}
