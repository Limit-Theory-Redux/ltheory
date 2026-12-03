// Asteroid field motes (AsteroidDebrisSystem, paired with effect/asteroid_debris_mote):
// specks of a field's dust round the camera, lit by the star. Every mote is a
// strip whose corners share its place in the unit cube (vertex_position);
// uv.x is how far back along its streak the corner is (0 = where it is now,
// 1 = where it was), uv.y the side (-1, 1); normal.x is its rank and normal.y
// its own 0..1. The cube wraps round the camera as the rock tiers' cubes do
// (include/asteroid_debris), and a mote shows as much as the field has there.
// Lit by the star with a forward lobe (dust glints toward the star), dark in
// the shade of the big rocks near the camera (a ray to the star against them).
#include common
#include view_block
#include vertex_base
#include math
#include asteroid_debris

#define streak (moteA.xyz)
#define widthPx1080 (moteA.w)
#define phaseG (moteC.x)
#define ambient (moteC.y)
#define segments (moteC.z)
#define opacity (moteC.w)

// rgb its light, before the fog
out vec3 moteLight;

// Nearer than this (units, ~1 m) a mote is not drawn: it would smear across the view
const float NEAR_W = 1e-4;

float hgPhase(float c, float g) {
  float g2 = g * g;
  return (1.0 - g2) / pow(1.0 + g2 - 2.0 * g * c, 1.5);
}

// How much of the star reaches camera-relative p past the big rocks
float starVisible(vec3 p) {
  float v = 1.0;
  int n = int(haloParams.x);
  for (int i = 0; i < 16; i++) {
    if (i >= n) break;
    vec3 oc = halos[i].xyz - p;
    float t = dot(oc, starDir);
    if (t > 0.0) {
      float R = halos[i].w;
      float miss = length(oc - t * starDir);
      v *= smoothstep(0.85 * R, 1.05 * R, miss);
    }
  }
  return v;
}

void main() {
  VS_BEGIN
  vec2 halfVp = 0.5 * ubo_viewport.zw;
  float widthPx = widthPx1080 * ubo_viewport.w / 1080.0;

  vec3 u = vertex_position;
  vec3 k;
  vec3 rel = dbCopy(u, k);
  float rank = vertex_normal.x;
  float own = vertex_normal.y;

  float presence = dbPresence(rel, k, u, rank);
  float there = smoothstep(rank, rank + 0.3, presence);

  vec4 c0 = mProj * (mView * vec4(rel, 1.0));
  vec4 c1 = mProj * (mView * vec4(rel + streak, 1.0));
  if (c0.w < NEAR_W || there <= 0.0) {
    moteLight = vec3(0.0);
    gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
    return;
  }
  float tMax = c1.w < NEAR_W ? (c0.w - NEAR_W) / (c0.w - c1.w) : 1.0;

  // This corner's point on screen, and a neighbour on the streak for its direction
  float t = vertex_uv.x * tMax;
  float dt = tMax / segments;
  float tn = vertex_uv.x < 0.999 ? t + dt : t - dt;
  vec4 ct = mix(c0, c1, t);
  vec2 p = ct.xy / ct.w * halfVp;
  vec4 cn = mix(c0, c1, tn);
  vec2 pn = cn.xy / cn.w * halfVp;
  vec2 toHead = tn > t ? p - pn : pn - p;
  float segLength = length(toHead);
  vec2 along = segLength > 1e-3 ? toHead / segLength : vec2(1.0, 0.0);
  vec2 side = vec2(-along.y, along.x);
  float w = widthPx * mix(0.7, 1.4, own);
  p += side * w * vertex_uv.y;
  if (vertex_uv.x < 0.001) p += along * w;
  if (vertex_uv.x > 0.999) p -= along * w;
  gl_Position = vec4(p / halfVp * ct.w, ct.z, ct.w);

  // Star light scattered toward the eye, and a little of the sky's
  float d = length(rel);
  vec3 toEye = -rel / max(d, 1e-9);
  float phase = mix(1.0, hgPhase(dot(-toEye, starDir), phaseG), 0.85);
  vec3 light = ubo_starLight.xyz * phase * starVisible(rel) + vec3(ambient);

  // Fade at the cube's rim and very near the eye; a longer streak spreads the
  // same light over more pixels
  float rim = dbFade(rel, 0.0);
  float nearFade = smoothstep(0.0, 0.04 * dbCell, d);
  vec2 head = c0.xy / c0.w * halfVp;
  vec4 cEnd = mix(c0, c1, tMax);
  float lengthPx = distance(head, cEnd.xy / cEnd.w * halfVp);
  float spread = pow(w / (w + lengthPx), 0.5);
  moteLight = moteB.rgb * moteB.w * light * (opacity * there * rim * nearFade * spread * mix(0.4, 1.0, own));
  pos = rel;
  VS_END
}
