#ifndef include_vacuum_blast
#define include_vacuum_blast

/* -- A blast in vacuum ---------------------------------------------------------------
   Gas let go in empty space meets nothing: it doesn't rise, roll, slow down or push a
   shock ahead of it. Every parcel keeps the speed and heading it was given, so the
   cloud keeps its pattern and only grows, its density falling with the cube of its
   size and what a ray meets with the square. Three things then change what is seen:
     - it cools as it spreads, from blue-white to a dull red;
     - hot gas is opaque, and clears once it has cooled (its electrons are bound again):
       first the fast, thin gas outside, then ever deeper, so the bright surface slows
       and falls back although nothing in the cloud does;
     - the metal and soot in it freeze out as dust, which glows a while and then only
       shows by the star's light and shade.
   The fast light gas breaks through the slower heavy gas in fingers, which point away
   from the middle.

   The blast's own space: its place over its reach now, turned by its seed. A point of
   it is the same parcel of gas from first to last.

   drawUser[0]  age, seed, life (s), the march's most steps
   drawUser[1]  xyz the middle (camera-relative), w its size: about how far its fire shows
   drawUser[2]  xyz the camera's up, w 1 for the fine structure too
   drawUser[3]  x its first heat (K), y its dust (0..1), z how far it breaks into fingers (0..1),
                w how opaque it starts
   drawUser[4]  rgb the colour its gas shines in as it clears, w how strongly
   drawUser[5]  xyz the way it is thrown (unit), w how much of it goes that way (0 all round, 1 a jet,
                SPLASH: out along the surface it struck, all round that way)
   drawUser[6]  its solid pieces: x the largest one's half width, y how fast they cool, z the seconds
                the eye sees at once (how long their streaks are); w the brightness of it all
----------------------------------------------------------------------------- */

#define age (drawUser[0].x)
#define seed (drawUser[0].y)
#define life (drawUser[0].z)
#define steps (drawUser[0].w)
#define origin (drawUser[1].xyz)
#define size (drawUser[1].w)
#define up (drawUser[2].xyz)
#define detail (drawUser[2].w)
#define firstHeat (drawUser[3].x)
#define dustShare (drawUser[3].y)
#define fingers (drawUser[3].z)
#define firstOpacity (drawUser[3].w)
#define gasColor (drawUser[4].rgb)
#define gasGlow (drawUser[4].w)
#define throwWay (drawUser[5].xyz)
#define throwShare (drawUser[5].w)
#define pieceWidth (drawUser[6].x)
#define pieceCooling (drawUser[6].y)
#define shutter (drawUser[6].z)
#define brightness (drawUser[6].w)

// The cloud's reach when it is let go and when its life ends, in sizes.
const float FIRST_REACH = 0.12;
const float LAST_REACH = 2.6;
const float SPLASH = 2.0;
// The fastest gas, in reaches (the fingers' tips).
const float FASTEST = 1.25;

float blastShare() { return life > 0.0 ? saturate(age / life) : 0.0; }

// How far the cloud's gas has come, in sizes.
float blastReach() { return mix(FIRST_REACH, LAST_REACH, blastShare()); }

// The world's axes to the blast's own, turned by its seed.
vec3 seedTurn(vec3 p) {
  float a = fract(seed * 0.7131) * TAU;
  float b = fract(seed * 0.3719) * TAU;
  p.xy = vec2(cos(a) * p.x + sin(a) * p.y, cos(a) * p.y - sin(a) * p.x);
  p.yz = vec2(cos(b) * p.y + sin(b) * p.z, cos(b) * p.z - sin(b) * p.y);
  return p;
}

// How much thinner a ray through it finds the cloud than at first.
float blastThinning() {
  float r = FIRST_REACH / blastReach();
  return r * r;
}

// The farthest gas that can still be seen, in reaches: outside it even a ray's whole path is clear.
float blastEdge() {
  return FASTEST * min(sqrt(log(1.0 + 900.0 * firstOpacity * blastThinning()) / 3.2), 1.0);
}

#endif
