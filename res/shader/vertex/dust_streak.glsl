// Space dust streaks (SpaceDustEntity, paired with effect/dust_streak.glsl).
// Every speck is a strip whose corners all share its place in the unit cube
// (vertex_position); uv.x is how far back along the streak the corner is
// (0 = where the speck is now, 1 = the far end) and uv.y the side (-1, 1).
// The cube is wrapped around the camera; each corner's point on the streak is
// projected, pushed out of the bubble (a disc on screen around the ship), and
// moved sideways by the width, across the direction the streak runs there.
// The strip is `widthPx` wide (scaled from 1080 lines to the target's height)
// and that much longer at each end, so a speck that doesn't move is a dot.
#include vertex_scene
#include math
#include streak

// The scene fragment stages' environment maps come first in group 0.
#group 0
uniform samplerCube envMap;
uniform samplerCube irMap;
#include fog

#define camFrac (drawUser[0].xyz)    // the camera's place in the cube (0..1)
#define cell (drawUser[0].w)         // cube size (game units)
#define streak (drawUser[1].xyz)     // where the speck was, relative to now
#define opacity (drawUser[1].w)
#define widthPx1080 (drawUser[2].x)
#define brightness (drawUser[2].y)
#define segments (drawUser[2].z)
#define bubbleNdc (drawUser[4].xy)   // the ship on screen
#define bubbleRadius (drawUser[4].z) // fraction of the screen height
#define bubbleStrength (drawUser[4].w)
#define bubbleCurl (drawUser[5].x)   // radians the bubble turns points at its centre

// x how bright the speck is here, y its own 0..1 (the same at all its corners)
out vec2 speck;

const float NEAR_W = 1e-4;

// A point on screen (pixels from the centre), pushed out of the
// bubble: at distance d from the ship it moves to sqrt(d^2 + B^2), so
// nothing stays inside radius B and points far away hardly move. It is also
// turned around the ship, by the curl times B^2 / (d^2 + B^2) (all of it at
// the centre, half at the rim, hardly any far away), so streaks bend around
// the bubble.
vec2 onScreen(vec4 c, vec2 halfVp) {
  vec2 p = c.xy / c.w * halfVp;
  float B = bubbleRadius * ubo_viewport.w * bubbleStrength;
  if (B <= 0.0) return p;
  vec2 ship = bubbleNdc * halfVp;
  vec2 q = p - ship;
  float d = length(q);
  vec2 dir = d > 1e-3 ? q / d : vec2(0.0, 1.0);
  float d2 = d * d;
  float B2 = B * B;
  float turn = bubbleCurl * B2 / (d2 + B2);
  float cs = cos(turn);
  float sn = sin(turn);
  dir = vec2(cs * dir.x - sn * dir.y, sn * dir.x + cs * dir.y);
  return ship + dir * sqrt(d2 + B2);
}

void main() {
  VS_BEGIN
  vec2 halfVp = 0.5 * ubo_viewport.zw;
  float widthPx = widthPx1080 * ubo_viewport.w / 1080.0;

  // Camera-relative place in the cube around the camera: -cell/2 .. cell/2
  vec3 rel = (fract(vertex_position - camFrac) - 0.5) * cell;

  // The two ends in clip space; clip coordinates are linear in the position,
  // so every point between is a mix of them
  vec4 c0 = mProj * (mView * vec4(rel, 1.0));
  vec4 c1 = mProj * (mView * vec4(rel + streak, 1.0));

  // Behind the camera: nothing. A streak running behind it is cut short.
  if (c0.w < NEAR_W) {
    speck = vec2(0.0);
    gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
    return;
  }
  float tMax = streakCut(c0, c1, NEAR_W);

  // This corner's point, and a neighbour on the streak for its direction
  float t, tn;
  streakAt(vertex_uv.x, tMax, segments, t, tn);
  vec4 ct = mix(c0, c1, t);
  vec2 p = streakCorner(onScreen(ct, halfVp), onScreen(mix(c0, c1, tn), halfVp), t, tn, vertex_uv, widthPx);
  gl_Position = vec4(p / halfVp * ct.w, ct.z, ct.w);

  // Fade out towards the cube's faces (where specks wrap) and very close to
  // the camera; a longer streak spreads the same light over more pixels
  vec3 a = abs(rel) / (0.5 * cell);
  float edge = max(a.x, max(a.y, a.z));
  float faces = 1.0 - smoothstep(0.6, 1.0, edge);
  float near = smoothstep(0.0, 0.05 * cell, length(rel));
  float lengthPx = distance(onScreen(c0, halfVp), onScreen(mix(c0, c1, tMax), halfVp));
  float spread = pow(widthPx / (widthPx + lengthPx), 0.5);
  // Specks nearly straight ahead (or behind) bunch up around the point the
  // ship heads for: dim them, so the middle of the view stays calm
  float streakLength = length(streak);
  float axial = streakLength > 1e-9 ? abs(dot(rel, streak)) / (length(rel) * streakLength + 1e-9) : 0.0;
  float centre = 1.0 - 0.85 * smoothstep(0.9, 0.995, axial);
  // The fog in front, once a corner: a streak is far thinner than a cell of its grid
  float fog = fogTo(rel + streak * t).a;
  float fade = opacity * brightness * faces * near * spread * centre * fog;

  speck = vec2(fade, fract(sin(dot(vertex_position, vec3(12.9898, 78.233, 37.719))) * 43758.5453));
  pos = rel;
  VS_END
}
