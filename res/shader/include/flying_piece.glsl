#ifndef include_flying_piece
#define include_flying_piece

/* -- A solid piece flying through space ----------------------------------------------
   What a blast or a laser throws off a body, drawn on a quad that covers the way the piece went
   while the eye saw this frame. From near by it is a body: a stone broken into flat faces, a torn
   plate of metal, or a drop of melt, tumbling, with a lit side and a dark one, hiding what lies
   behind it. Small or fast it is the streak such a body leaves: the share of the time its disc was
   over a pixel, worked out exactly, so its ends are round and it is never cut off.

   Usage: piecePlace() of include/flying_piece_vertex places a corner; effect/blast_pieces draws it.
   What goes from one to the other:
     pieceWay     xy where it is now, zw where it was when the eye began to see this frame (pixels from
                  the screen's centre)
     pieceBody    x its radius, y the radius drawn (pixels), z of what it is (PIECE_*), w a number of its own
     pieceGlow    xyz the light of its own heat, w how much of it is left (it fades out)
     pieceSun     the star's light on it, square to it
     pieceX, Y, Z the screen's right and up and the way to the eye, in the piece's own frame
     pieceStar    the way to the star, in that frame
     pieceAt      the corner in pixels, times w, and w: divided, it runs evenly over the screen
----------------------------------------------------------------------------- */

// Of what a piece is.
#define PIECE_STONE 0.0
#define PIECE_METAL 1.0
#define PIECE_DROP 2.0

#endif
