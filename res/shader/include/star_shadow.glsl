/* -- Star shadow map ------------------------------------------------------------
   The light-space frame the shadow pass (vertex/shadow, fragment/light/shadow_depth)
   renders the casters in and the directional light reads back. The star is a
   directional light, so its view is an orthographic box: axes R, U across the
   light and F along it (from the star toward the scene), camera-relative.
   Each cascade is a square of the atlas, centred on the eye (snapped to its
   texels so the shadows hold still as the camera moves); the map stores the
   distance along F (world units) of the nearest caster.
----------------------------------------------------------------------------- */

// Light-space position of camera-relative p: (across R, across U, along F)
vec3 shadowLightSpace(vec3 p, vec3 R, vec3 U, vec3 F) {
  return vec3(dot(p, R), dot(p, U), dot(p, F));
}
