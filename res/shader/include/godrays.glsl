#ifndef include_godrays
#define include_godrays

/* -- God rays: the star on screen ---------------------------------------------
   Usage: #include godrays (after fragment: needs the ViewBlock).
     godRaySunUV()   where the star (starDir) projects, in uv (may be off screen)
     godRayFade()    1 with the star on screen, to 0 as it leaves it by half a
                     screen or turns behind the camera
----------------------------------------------------------------------------- */

// The star in view space: the inverse of the rotation the fullscreen rays are
// built with (vertex/fullscreen_ray: worldDir = mat3(mViewInv) * viewDir), so
// it lands exactly where worldDir points at it. Only the diagonal of the
// projection is used, which is the same whichever way the matrix is stored.
vec3 godRaySunView() {
  return transpose(mat3(mViewInv)) * starDir;
}

vec2 godRaySunUV() {
  vec3 v = godRaySunView();
  vec2 ndc = vec2(mProj[0][0], mProj[1][1]) * v.xy / max(-v.z, 1e-6);
  return 0.5 * ndc + 0.5;
}

float godRayFade() {
  vec3 v = godRaySunView();
  float facing = -v.z;  // cosine to the view axis
  if (facing <= 0.0) return 0.0;
  vec2 ndc = vec2(mProj[0][0], mProj[1][1]) * v.xy / facing;
  float out_ = max(abs(ndc.x), abs(ndc.y)) - 1.0;   // 0 on the screen's edge
  // Also fade as the star nears 90 degrees off the view axis, where the
  // projection runs to infinity.
  return (1.0 - smoothstep(0.0, 1.0, out_)) * smoothstep(0.05, 0.3, facing);
}

#endif
