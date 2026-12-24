#version 330

const float farPlane  = 1.0e8;

// The scene's near plane (world units; include/scene_depth).
const float sceneNear = 1.0e-6;

// What the scene's depth buffer holds `ahead` world units before the eye, along its view: for a fragment
// shader that places what it draws itself (a volume). A surface leaves it to the rasteriser.
float sceneDepthAt(float ahead) {
  return sceneNear / max(ahead, sceneNear);
}
