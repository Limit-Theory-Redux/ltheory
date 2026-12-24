#ifndef include_rock_spray
#define include_rock_spray

/* -- What a strong laser drives out of rock in vacuum --------------------------------
   The rock boils where the beam meets it. Its vapour streams out of the surface, square to
   it and thinning as it spreads, and takes drops of melt and chips of stone along. Nothing
   slows or bends them: each flies straight at the speed it left with. The drops leave
   glowing and cool as they fly, the small ones first; the chips are cold and only show by
   the star's light, flashing as they tumble.

   drawUser[0]  x how long the laser has been on (s), y how long it has been off again (below 0: it is on),
                z how long a piece is followed (s), w seed
   drawUser[1]  x the plume's quad's half size (vertex/billboard/quad_draw), y the largest drop's half width,
                z how far the plume shows, w how fast a drop cools
   drawUser[2]  xyz the way out of the rock (unit), w the fastest drop's speed
   drawUser[3]  xyz how fast the spot moves, w the hottest drop's heat (K)
   drawUser[4]  xyz the spot (camera-relative), w brightness
   drawUser[5]  x the seconds the eye sees at once (how long a streak is)
----------------------------------------------------------------------------- */

#define onFor (drawUser[0].x)
#define offFor (drawUser[0].y)
#define followed (drawUser[0].z)
#define seed (drawUser[0].w)
#define spot (drawUser[4].xyz)
#define dropWidth (drawUser[1].y)
#define outward (drawUser[2].xyz)
#define fastest (drawUser[2].w)
#define spotMoves (drawUser[3].xyz)
#define hottest (drawUser[3].w)
#define dropCooling (drawUser[1].w)
#define shutter (drawUser[5].x)
#define brightness (drawUser[4].w)
#define plumeReach (drawUser[1].z)

// How hard the rock gives at a moment since the laser came on, 0..1: it lets go in bouts, not evenly.
float bout(float t) {
  return 0.5 + 0.5 * sin(t * 6.1 + 2.3 * sin(t * 2.7 + seed) + seed);
}

#endif
