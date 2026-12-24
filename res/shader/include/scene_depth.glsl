/* -- Scene depth (vertex) ---------------------------------------------------------
   The scene's depth buffer holds `sceneNear` over the distance ahead of the eye: 1 at
   the near plane, 0 infinitely far. That is linear across the screen, so the rasteriser
   interpolates it exactly and a surface's fragment shader writes no depth: hidden
   surfaces are thrown out before they are shaded. As a float it is about as precise at
   any distance. Nearer is greater: the scene's pipelines test GreaterEqual, its passes
   clear to 0.

   A vertex shader hands its projected position through `sceneDepth` (`VS_END` does).
   Its z reaches the clip position in the renderer's wrapper round `main`
   (command_executor_wgpu/shader.rs), past the remap that turns the z of every other
   shader from -w..w to 0..w: that would round it away.
----------------------------------------------------------------------------- */

#ifndef include_scene_depth
#define include_scene_depth

#define SCENE_DEPTH

// The clip z of the vertex, 0..w; below 0 while the shader places its own.
float sceneClipZ = -1.0;

vec4 sceneDepth(vec4 p) {
  sceneClipZ = sceneNear;
  return p;
}

// Infinitely far: behind everything drawn.
vec4 sceneBackdrop(vec4 p) {
  sceneClipZ = 0.0;
  return p;
}

#endif
