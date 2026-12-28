#ifndef include_haze_depth
#define include_haze_depth

/* -- How thick the space haze is ----------------------------------------------------
   The one place that says how much the haze takes of a thing by its distance: ships,
   rocks, planets, their air, beams and plumes all fade alike, wherever they are drawn.

     spaceHaze            the haze's strength (the setting; 1 = default)
     spaceFogDensity      its extinction per world unit, far off
     spaceHazeSigma(d)    its extinction per world unit, d from the eye
     spaceHazeDepth(d)    its optical depth from the eye to there
     spaceHazeThrough(d)  how much of a thing there shows through it
     spaceFogMax          the most of a thing it can hide
----------------------------------------------------------------------------- */

const float spaceFogBaseDensity = 0.8e-3; // per world unit: 21 % at 300, 55 % at 1000, capped at spaceFogMax beyond
const float spaceNearHaze  = 0.13;     // the optical depth the haze has more within the first hundreds of km..
const float spaceNearReach = 18.0;     // ..and over how far it builds up: 1 % at 1, 3 % at 5, 6 % at 10, 13 % at 40
const float spaceFogBaseMax     = 0.9;    // the most the haze takes: a far planet is mostly veiled, still a shape

// The haze's strength, Settings > Graphics > Space Haze (Renderer:setSpaceHaze,
// the w of the view block's star direction): 0 none, 1 the default, 2 twice as
// dense. The medium thickens with it; how much it can veil and its veil over
// the backdrop grow with it up to the default, then only a little more.
#define spaceHaze (ubo_starDir.w)
#define spaceFogDensity (spaceFogBaseDensity * spaceHaze)
float spaceNearDepth(float d) { return spaceNearHaze * (1.0 - exp(-d / spaceNearReach)); }
#define spaceHazeSigma(d) (spaceHaze * (spaceFogBaseDensity + spaceNearHaze / spaceNearReach * exp(-(d) / spaceNearReach)))
#define spaceHazeDepth(d) (spaceHaze * (spaceFogBaseDensity * (d) + spaceNearDepth(d)))
float spaceFogMaxAt(float strength) {
  return min(spaceFogBaseMax * strength, mix(spaceFogBaseMax, 0.97, clamp(strength - 1.0, 0.0, 1.0)));
}
#define spaceFogMax (spaceFogMaxAt(spaceHaze))
#define spaceHazeThrough(d) (max(exp(-spaceHazeDepth(d)), 1.0 - spaceFogMax))

#endif
