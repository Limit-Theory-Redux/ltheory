/* -- The map's rocks as meshes (group 2) ------------------------------------------
   The per-draw block of `map/rock` (`Modules/Map/Render/MapRenderer:drawRocks`): one
   rock of a belt or ring, its real mesh, relative to the eye.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
  mat4 rockView;   // rotation only: eye at the origin
  mat4 rockProj;
  mat4 rockModel;  // the mesh to its place relative to the eye
  vec4 rockColor;  // rgb; a: strength
  vec4 rockLight;  // xyz: the way to the star; w: the nearest distance drawn
  vec4 rockLook;   // x: its radius on screen, pixels; y: time, seconds
};
