#ifndef include_wormhole_rays
#define include_wormhole_rays

/* -- Light rays round a natural wormhole -------------------------------------------
   A natural wormhole is a ball: from every side one looks through its throat into the sky of the other system. How
   light runs near it is worked out for the wormhole of "Visualizing Interstellar's Wormhole" (James, von Tunzelmann,
   Franklin, Thorne, 2015): a throat of radius 1 and a length, whose space widens to flat space over the bending
   width. All around it is alike, so a ray stays in the plane through the eye and the ball's middle, and all there
   is to know is the angle it sweeps round the middle for how far off the middle it passes. That is
   traced once a frame for one line of rays from where the eye is (light/wormhole_rays) and read here.

   Lengths are in the ball's radii. b is how far off the middle a ray would pass if nothing bent it, as seen from the
   eye: < 1 it goes through, > 1 it comes past.

   The table `texRays` (`RAY_COUNT` texels a row):
     row 0  b = 1 - (1 - u)^2, through: the angle swept, from the eye to far out on the other side
     row 1  b = 1 + (raysReach - 1) u^2, past: how far it is turned toward the middle, none at the end of the row

   Its values ride in the draw block's free slots (`NaturalWormholeSystem`):
   drawUser[0]: xyz the ball's middle (camera-relative), w the wormhole's radius (world units)
   drawUser[1]: xyz the axis its gas turns round, w seconds (wrapped)
   drawUser[2]: xyz an axis across that, w its seed
   drawUser[3]: x how far it is in trouble (0 calm .. 1 about to close), y how much gas is round it,
                z what that is made of, w how far its edge wobbles (radii)
   drawUser[4]: x how far off the eye is (the ball's radii), y how far out light is bent (radii), z the most steps
                through its gas, w a pixel's angle
   drawUser[5]: x how much of all this is drawn (0..1), y how bright the other sky is,
                z how far mist hides it (0..1), w 1 where the picture itself is bent, 0 the sky alone
   drawUser[6]: x the light of a surge (0..1), y the ball's size in the wormhole's (0 closed .. 1), z which stars,
                w how bright the other sky's stars are

   Usage: #include wormhole_rays (after `texRays`)
     sweptThrough(b)   the angle a ray sweeps that goes through, b < 1
     turnedPast(b)     how far one that comes past is turned
     ballMiss(d)       how far off the ball's middle the ray `d` (any length) passes, against its edge there: < 1 it
                       goes through (the ball's radii; anything large away from it)
     ballWobble(n)     how far the ball's surface stands out the way `n` (unit, from its middle; radii)
----------------------------------------------------------------------------- */

#include draw_block

#define nwMiddle (drawUser[0].xyz)
#define nwRadius (drawUser[0].w)
#define nwSeconds (drawUser[1].w)
#define nwSeed (drawUser[2].w)
#define nwTrouble (drawUser[3].x)
#define nwGas (drawUser[3].y)
#define nwKind (drawUser[3].z)
#define nwWobble (drawUser[3].w)
#define nwAway (drawUser[4].x)
#define nwReach (drawUser[4].y)
#define nwPixel (drawUser[4].w)
#define nwSurge (drawUser[6].x)
#define nwSize (drawUser[6].y)

#define RAY_COUNT 512

float rayAt(float u, int row) {
  float x = clamp(u * float(RAY_COUNT) - 0.5, 0.0, float(RAY_COUNT - 1));
  int i = min(int(x), RAY_COUNT - 2);
  return mix(texelFetch(texRays, ivec2(i, row), 0).x, texelFetch(texRays, ivec2(i + 1, row), 0).x, x - float(i));
}

float sweptThrough(float b) { return rayAt(1.0 - sqrt(max(1.0 - b, 0.0)), 0); }

float turnedPast(float b) { return rayAt(sqrt(max(b - 1.0, 0.0) / max(nwReach - 1.0, 1e-3)), 1); }

float ballWobble(vec3 n) {
  if (nwWobble <= 0.0) return 0.0;
  // Broad, smooth and slow, as a drop of water sways: a few waves over the whole ball, none alike.
  float t = nwSeconds, k = nwSeed;
  float w = sin(dot(n, vec3(2.1, 1.3, -1.7)) + 0.61 * t + k)
          + 0.8 * sin(dot(n, vec3(-1.9, 2.6, 1.2)) - 0.47 * t + 2.3 * k)
          + 0.55 * sin(dot(n, vec3(3.1, -2.2, 3.3)) + 0.83 * t + 3.9 * k)
          + 0.35 * sin(dot(n, vec3(-4.6, -3.7, 3.9)) - 1.07 * t + 5.1 * k);
  return nwWobble * 0.37 * w;
}

float ballMiss(vec3 d) {
  vec3 toC = normalize(nwMiddle);
  d = normalize(d);
  float facing = dot(d, toC);
  if (facing <= 0.0) return 1e6;
  vec3 e = d - toC * facing;
  float b = nwAway * length(e);
  if (b > 1.6) return b;
  vec3 n = b < 1.0 ? e * nwAway - toC * sqrt(1.0 - b * b) : e / max(length(e), 1e-7);
  return b / (1.0 + ballWobble(n));
}

#endif
