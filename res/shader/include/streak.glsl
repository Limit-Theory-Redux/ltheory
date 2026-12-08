#ifndef include_streak
#define include_streak

/* -- Specks drawn as streaks -----------------------------------------------------
   A speck streaks from where it is (clip c0) back to where it was (clip c1), in
   strips of `segments` pieces (StreakStrips.lua): a corner's uv.x is how far back
   along the streak it is, uv.y its side. The callers project the points on the
   streak themselves (the space dust bends them round its bubble); these place a
   corner on screen. Used by vertex/dust_streak and vertex/asteroid_debris_mote.
----------------------------------------------------------------------------- */

// How much of the streak is in front of the near plane (`nearW`, clip w): a
// streak running behind the camera is cut short
float streakCut(vec4 c0, vec4 c1, float nearW) {
  return c1.w < nearW ? (c0.w - nearW) / (c0.w - c1.w) : 1.0;
}

// Where along the streak (0..tMax) the corner at `uvx` lies, and a neighbour on
// it, for the direction the streak runs there
void streakAt(float uvx, float tMax, float segments, out float t, out float tn) {
  t = uvx * tMax;
  float dt = tMax / segments;
  tn = uvx < 0.999 ? t + dt : t - dt;
}

// The corner on screen (pixels from the centre): its point `p` on the streak,
// moved `w` pixels to its side (uv.y) across the direction toward its
// neighbour `pn`, and `w` past the streak's ends, so a speck at rest is a dot
vec2 streakCorner(vec2 p, vec2 pn, float t, float tn, vec2 uv, float w) {
  vec2 toHead = tn > t ? p - pn : pn - p; // toward where the speck is now
  float segLength = length(toHead);
  vec2 along = segLength > 1e-3 ? toHead / segLength : vec2(1.0, 0.0);
  vec2 side = vec2(-along.y, along.x);
  p += side * w * uv.y;
  if (uv.x < 0.001) p += along * w;
  if (uv.x > 0.999) p -= along * w;
  return p;
}

#endif
