#ifndef include_flying_piece_vertex
#define include_flying_piece_vertex

#include streak
#include flying_piece

flat out vec4 pieceWay;
flat out vec4 pieceBody;
flat out vec4 pieceGlow;
flat out vec3 pieceSun;
flat out vec3 pieceX;
flat out vec3 pieceY;
flat out vec3 pieceZ;
flat out vec3 pieceStar;
out vec3 pieceAt;

const float PIECE_NEAR_W = 1e-4;
// The smallest radius drawn (pixels at 1080 lines): a smaller piece is dimmer instead.
const float LEAST_PX = 0.8;

// Draws nothing of it.
void pieceNone() {
  pieceWay = pieceBody = pieceGlow = vec4(0.0);
  pieceSun = pieceX = pieceY = pieceZ = pieceStar = pieceAt = vec3(0.0);
  gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
}

// `v` turned by `angle` round the unit axis `k`.
vec3 pieceTurned(vec3 v, vec3 k, float angle) {
  float c = cos(angle);
  return v * c + cross(k, v) * sin(angle) + k * (dot(k, v) * (1.0 - c));
}

/* Places the corner `uv` (StreakStrips) of the piece that is at `now` and was at `then` (camera-relative),
   `radius` across its middle, `kind` of PIECE_*, turned by `angle` round `axis`, shining `glow` of itself,
   `left` of it to be seen. `own` is a number of its own (0..1). */
void piecePlace(vec2 uv, vec3 now, vec3 then, float radius, float kind, float own, vec3 axis, float angle, vec3 glow,
                float left) {
  vec4 c0 = mProj * (mView * vec4(now, 1.0));
  vec4 c1 = mProj * (mView * vec4(then, 1.0));
  if (c0.w < PIECE_NEAR_W || left <= 0.0) { pieceNone(); return; }
  vec2 halfVp = 0.5 * ubo_viewport.zw;
  float tMax = streakCut(c0, c1, PIECE_NEAR_W);
  c1 = mix(c0, c1, tMax);
  float t, tn;
  streakAt(uv.x, 1.0, 1.0, t, tn);
  vec4 ct = mix(c0, c1, t);
  vec2 head = c0.xy / c0.w * halfVp, tail = c1.xy / c1.w * halfVp;
  float truePx = radius * mProj[1][1] / c0.w * halfVp.y;
  float drawnPx = max(truePx, LEAST_PX * ubo_viewport.w / 1080.0);
  vec2 p = streakCorner(t < 0.5 ? head : tail, t < 0.5 ? tail : head, t, tn, uv, drawnPx + 1.5);

  // The screen's frame at the piece, turned into the piece's own as it tumbles.
  vec3 toEye = -normalize(now);
  vec3 right = vec3(mView[0][0], mView[1][0], mView[2][0]);
  right = normalize(right - toEye * dot(right, toEye));
  pieceX = pieceTurned(right, axis, angle);
  pieceY = pieceTurned(cross(toEye, right), axis, angle);
  pieceZ = pieceTurned(toEye, axis, angle);
  pieceStar = pieceTurned(normalize(starDir), axis, angle);
  pieceWay = vec4(head, tail);
  pieceBody = vec4(truePx, drawnPx, kind, own);
  pieceGlow = vec4(glow, left);
  pieceSun = ubo_starLight.xyz;
  pieceAt = vec3(p * ct.w, ct.w);
  gl_Position = vec4(p / halfVp * ct.w, ct.z, ct.w);
}

#endif
