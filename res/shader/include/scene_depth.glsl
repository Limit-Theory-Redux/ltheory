// Shared opaque linear scene depth helper (zBufferL, R32F).
// Bound on group 3, input slot 0 via `pass:setInput(0, tex:mipView(0), Samplers.Point)`.
// Returns the linear distance from the camera in world units, or a large sentinel
// (1e20) when the opaque buffer is empty (0.0) or using a 1x1 zero-depth fallback.
// Include after `#include draw_block` so `#group 3` does not affect earlier uniforms.

#group 3
uniform sampler2D sceneDepth;

float readSceneDepthWorld() {
  ivec2 depthSize = textureSize(sceneDepth, 0);
  ivec2 pix = clamp(ivec2(gl_FragCoord.xy), ivec2(0), depthSize - ivec2(1));
  float d = texelFetch(sceneDepth, pix, 0).x;
  return (d > 0.0) ? d : 1e20;
}
