#ifndef include_beam
#define include_beam

/* -- A beam's pixel -------------------------------------------------------------------
   What the beams' fragment stages share (vertex/billboard/beam): their values, and
   where the pixel's view ray passes the beam, which holds from every side.

   Usage: #include beam, after `fragment` and `draw_block`
     BeamPoint b = beamPoint();
       b.x       across the beam, in its half widths (its sign the side)
       b.s       from the beam, all round it, in its half widths
       b.travel  0 at the muzzle, 1 at the end
       b.along   from the muzzle, in half widths: patterns keep their pitch at any length
       b.light   what its light is worth here: more down its length, less where it is
                 spread over a pixel wider than itself
       b.pixels  its half width in pixels, for `glowLine`
       b.detail  0..1, how much of its fine structure the pixels can show
----------------------------------------------------------------------------- */

#include math
#include lattice_noise
#include glow_capsule

flat in vec3 vSide;
in float vFog;

// The least half width a beam is drawn with, in pixels (vertex/billboard/beam has it too).
#define BEAM_PIXELS 1.5

#define color (drawUser[0].xyz)
#define alpha (drawUser[0].w)
#define seed (drawUser[1].z)
#define time (drawUser[1].w)

struct BeamPoint {
  float x;
  float s;
  float travel;
  float along;
  float light;
  float pixels;
  float detail;
};

BeamPoint beamPoint() {
  vec3 a = mWorld[3].xyz - eye;
  float halfWidth = drawUser[1].x;
  float len = drawUser[1].y;
  GlowRay g = glowRay(a, drawUser[2].xyz, len, normalize(pos - eye), 3.0);
  float dist = length(a + drawUser[2].xyz * g.along);
  float pixel = 2.0 / (mProj[1][1] * ubo_viewport.w);
  float drawn = max(halfWidth, dist * max(drawUser[2].w, BEAM_PIXELS * pixel));
  BeamPoint b;
  b.x = dot(g.off, vSide) / drawn;
  b.s = length(g.off) / drawn;
  b.travel = g.along / max(len, 1e-9);
  b.along = g.along / max(halfWidth, 1e-9);
  // Half of what spreading it takes away: a thin beam far off dims, and stays in sight.
  // It ends where the beam does, round its last bit of width.
  b.light = g.depth * sqrt(halfWidth / drawn) * saturate((1.1 - b.s) * 5.0) * exp(-pow2(g.past / drawn * 5.0));
  b.pixels = drawn / max(dist * pixel, 1e-9);
  b.detail = smoothstep(2.0, 5.0, b.pixels);
  return b;
}

#endif
