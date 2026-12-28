#ifndef include_haze_depth
#define include_haze_depth

/* -- How thick the space haze is ----------------------------------------------------
   The one place that says how much the haze takes of a thing by its distance: ships,
   rocks, planets, their air, beams and plumes all fade alike, wherever they are drawn.

     spaceHaze            the haze's strength (the setting; 1 = default)
     spaceFogDensity      its extinction per world unit, far off
     spaceNearSigma(d)    what it has more near the eye, d from it
     spaceHazeDepth(d)    its optical depth from the eye to there
     spaceHazeThrough(d)  how much of a thing there shows through it
     spaceFogMax          the most of a thing it can hide
     spaceHazeFill(d)     how much of its veil still grows there
----------------------------------------------------------------------------- */

const float spaceFogBaseDensity = 0.8e-3; // per world unit: 21 % at 300, 55 % at 1000, capped at spaceFogMax beyond
const float spaceNearHaze  = 0.3;      // the optical depth the haze has more within the first hundreds of km..
const float spaceNearReach = 12.0;     // ..and over how far it builds up: 2 % at 1, 10 % at 5, 16 % at 10, 25 % at 40
const float spaceFogBaseMax = 0.4;     // the most the haze takes of what is far away, the sky behind everything too

// The haze's strength, Settings > Graphics > Space Haze (Renderer:setSpaceHaze,
// the w of the view block's star direction): 0 none, 1 the default, 2 twice as
// dense. The medium thickens with it; how much it can veil and its veil over
// the backdrop grow with it up to the default, then only a little more.
#define spaceHaze (ubo_starDir.w)
#define spaceFogDensity (spaceFogBaseDensity * spaceHaze)
float spaceNearDepth(float d) { return spaceNearHaze * (1.0 - exp(-d / spaceNearReach)); }
#define spaceNearSigma(d) (spaceHaze * (spaceNearHaze / spaceNearReach) * exp(-(d) / spaceNearReach))
#define spaceHazeDepth(d) (spaceHaze * (spaceFogBaseDensity * (d) + spaceNearDepth(d)))
// Its light comes from no further than this: from endless haze every way would fill up alike, its banks and the
// gaps between them no more to be told apart.
const float spaceHazeFar = 1100.0;
float spaceHazeReach(float d) { return exp(-(d * d) / (spaceHazeFar * spaceHazeFar)); }
float spaceFogMaxAt(float strength) {
  return min(spaceFogBaseMax * strength, mix(spaceFogBaseMax, 0.8, clamp(strength - 1.0, 0.0, 1.0)));
}
#define spaceFogMax (spaceFogMaxAt(spaceHaze))
#define spaceHazeThrough(d) (max(exp(-spaceHazeDepth(d)), 1.0 - spaceFogMax))
// How much of the haze's veil still grows at d: 1, and 0 where it hides the most it can.
float spaceHazeFill(float d) {
  float least = 1.0 - spaceFogMax;
  return least > 0.0 ? smoothstep(least * 0.85, least * 1.15, exp(-spaceHazeDepth(d))) : 1.0;
}

#endif
