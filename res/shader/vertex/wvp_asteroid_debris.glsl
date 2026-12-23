/* -- Asteroid debris rocks (AsteroidDebrisSystem) -----------------------------------
   One instance per slot of a rock tier (include/asteroid_debris), placed once
   this frame by gen/asteroid_debris_place: this only fetches its centre, size,
   turn, squash and tint (texels (2 slot, shape - 1) and the one after of the
   two placement textures). A slot that is not there, or not in this draw's LOD band
   (fadeParams.z: 0 all, 1 nearer than fadeParams.y, 2 from there on), collapses
   to a point outside the view.
----------------------------------------------------------------------------- */

#include vertex
#include asteroid_debris

// Group 2: the placement textures, beside the DebrisParams block
#group 2
uniform sampler2D placeA;  // per slot two texels: centre and size, then squash and tint
uniform sampler2D placeB;  // turn (quaternion), in the first

layout(location = 10) in uint instanceIndex;

out float vertScale;
flat out float vertJitter;
// From here to the eye, in the axes of the mesh (any length)
out vec3 vertView;
flat out vec4 vSurfA;
out vec4 vSurfB;
out vec4 vSurfC;
out vec4 vSurfD;
out vec4 vSurfE;

void main() {
  VS_BEGIN
  ivec2 at = ivec2(2 * int(instanceIndex), int(fadeParams.w) - 1);
  vec4 c0 = texelFetch(placeA, at, 0);
  vec4 c2 = texelFetch(placeA, at + ivec2(1, 0), 0);
  float d = length(c0.xyz);
  float band = fadeParams.z;
  bool inBand = band < 0.5 || (band < 1.5 ? d < fadeParams.y : d >= fadeParams.y);
  vertScale = c0.w;
  vertJitter = c2.w;
  vSurfA = surfA;
  vSurfB = surfB;
  vSurfC = surfC;
  vSurfD = surfD;
  vSurfE = surfE;
  if (c0.w <= 0.0 || !inBand) {
    gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
    pos = vec3(0.0);
    normal = vec3(0.0, 0.0, 1.0);
    vertView = normal;
    return;
  }
  vec4 c1 = texelFetch(placeB, at, 0);
  vec3 wp, wn;
  dbPlacedVertex(c0, c1, c2, vertex_position, vertex_normal, wp, wn);
  normal = wn;
  pos = wp;
  vertView = dbRotate(vec4(-c1.xyz, c1.w), eye - wp) / c2.xyz;
  gl_Position = mProj * (mView * vec4(wp, 1.0));
  VS_END
}
