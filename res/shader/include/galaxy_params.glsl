/* -- A galaxy's parameters (group 2) ----------------------------------------------
   What a galaxy's picture is made from (`Modules/Map/Render/GalaxyPicture`): the
   terms its systems are placed by (`Shared/Galaxy/GalaxyField`), how its shape
   looks (the ruleset's `looks`) and where it is seen from. Positions are in the
   galaxy's radii, z its height; the picture's plane reaches GALAXY_REACH each way.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Galaxy {
  mat4 gView;       // the map's view: rotation only
  vec4 gEye;        // xyz: the eye; w: how much of the clusters' heights is left (0: flat)
  vec4 gLens;       // xy: the projection's scale; z: a pixel's width a unit away; w: the picture's strength
  vec4 gDisc;       // x: weight; y: its light's scale
  vec4 gCore;       // x: weight; y: radius; z: height
  vec4 gArms;       // x: weight; y: how many; z: twist, radians a radius; w: width, of the gap between arms
  vec4 gArmsB;      // x: scale; y: offset, radians; zw: how far the bar's ends turn them, and over what radius
  vec4 gBar;        // x: weight; y: length; z: width; w: angle, radians
  vec4 gRing;       // x: weight; y: radius; z: width
  vec4 gClusters;   // x: weight; y: their size; z: how many
  vec4 gLook;       // x: gas (0: none); y: dust; z: young stars; w: how far a disc without arms is wound
  vec4 gThick;      // half heights: x: old stars; y: young stars; z: dust; w: where the galaxy ends
  vec4 gBulge;      // x: the core's light; y, z: how it falls off
  vec4 gSeed;       // x: the noise's seed
  vec4 gMark;       // xy: a mark on the picture, 0 .. 1 across and up; z: the dark spot round it, of its height (0: none)
  vec4 gCentre[16]; // a cluster's place, and its weight
};

const float GALAXY_REACH = 1.4;

float gauss(float x) {
  return exp(-0.5 * x * x);
}
