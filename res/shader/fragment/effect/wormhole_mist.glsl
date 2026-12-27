#include fragment

#group 3
uniform sampler3D fogNoise; // gen/fog_noise: r smooth, g ridged, b billows, a a second smooth one

#include draw_block
#include gamma
#define LANE_WALLS
#include wormhole_old_sky
#include wormhole_tunnel

/* What fills the opening at the far end of a jump's lane (include/wormhole_tunnel, over
   effect/wormhole_lane's walls): until the next system is there, the tunnel's own gas, which winds on; then that
   parts, and the mist behind it, lit by the system's star, clears from the star outward onto the system itself. Its
   light is drawn over the walls' far end too, so no edge shows where they meet. Where the tunnel bends across the
   way, the gas of its walls lies before the opening: it dims the star, its glow and the mist, and is drawn over
   whatever shows through the hole.
   Premultiplied: rgb the light, a how much of what lies behind it hides. */

// The star's glow in the mist is left out below this share of its light.
const float kLeastGlow = 0.002;
// How much of the star's glow is left away from it once the mist has cleared, and how far from it that still is whole
// (its radii).
const float kThinMist = 0.12;
const float kGlowKept = 2.5;

void main() {
  vec3 V = normalize(vertPos);
  vec3 d = laneFrame(V);
  Lane w = laneNow();
  float inside = 1.0, ringGlow = 0.0;
  if (w.mouth > 0.0) {
    // The way in: only through its ring, whose rim shines a little.
    float e = laneMouth(d, w);
    inside = 1.0 - smoothstep(0.98, 1.0, e);
    // Brightest while it opens; no light where it is only a point.
    float opening = 4.0 * w.width * (1.0 - w.width);
    float off = (e - 1.0) * w.width;
    // (Without a ring to hold it its rim is a ship's gas, light/wormhole_gas.)
    ringGlow = (1.0 - laneRough()) * (exp(-pow2(off / 0.05)) + 0.3 * exp(-abs(off) / 0.16)) * (0.25 + opening)
        * smoothstep(0.0, 0.8, w.mouth) * smoothstep(0.0, 0.1, w.width);
  }
  float u = w.ahead <= 0.0 ? 0.0 : throughRing(d, w.aside, w.ahead);
  vec2 n = w.ahead <= 0.0 ? vec2(1.0, 0.0) : d.xy * (w.ahead / max(d.z, 1e-4)) - w.aside;
  n /= max(length(n), 1e-4);
  float cover = 0.0, clear = w.shown;
  float px = 2.0 / (mProj[1][1] * ubo_viewport.w);
  vec3 c = vec3(0.0);
  // (Before the end shows the walls run on through it.)
  if (w.shown > 0.0 && u < 1.9) {
    vec4 a = tunnelNoise(vec3(n * u * 1.3, w.fixedAt * 0.05 + w.stir * 0.03 + 3.0), 0.02 * max(w.ahead, 1.0));
    float gone = 2.3 * (1.0 - w.mist);
    // Whole up to the walls' end, then thinning unevenly over them.
    cover = (1.0 - smoothstep(1.0, 1.35 + 0.5 * a.x, u)) * smoothstep(gone - 0.6, gone, u + 0.5 * a.x);
    c = farMist(w, u, n) * cover;
    // Torn as the walls are, and streaming by with them.
    vec3 at = vec3(n * u * 0.6, w.fixedAt * 0.12 + w.stir * 0.03 + 7.0);
    clear *= tunnelClear(d, w, tunnelNoise(at, 0.02 * max(w.ahead, 1.0)).x).x;
  }
  vec2 star = farStar(d, w) * vec2(w.shown, 1.0);
  // The star itself goes long before the light of the mist round it does.
  float disc = star.x * cover * pow(clear, kDirectDepth - 1.0);
  c = c * (1.0 - disc) + w.star * (disc * 9.0);
  // The rim of the opening, where the light of all round it gathers.
  float rim = 0.0;
  if (u < 2.0) {
    float uneven = tunnelNoise(vec3(n * 0.9, w.fixedAt * 0.04 + w.stir * 0.02 + 5.0), 0.02 * max(w.ahead, 1.0)).x;
    rim = exp(-pow2((u - 1.0 - 0.12 * uneven) / 0.16)) * smoothstep(0.25, 0.8, uneven) * smoothstep(0.3, 2.5, w.ahead);
  }
  c += (vec3(0.07, 0.10, 0.24) + 0.08 * w.star) * rim;
  c *= clear;
  cover *= clear;
  // The walls leave the opening out: the gas before it is drawn here, as they are beside it.
  if (w.shown > 0.0 && u < 1.0 && clear < 0.995) {
    c += tunnelLight(d, w, px) * (1.0 - clear);
    cover += 1.0 - clear;
  }
  // Its glow lies in the mist all along the way: what of that lies before the walls, as far as the star shines on it.
  // With the mist gone only close to the star, or it would lie over the whole system.
  float off = length(d - w.toStar) / (kGlowKept * max(w.starAng, 1e-4));
  float near = mix(kThinMist, 1.0, 1.0 / (1.0 + pow2(off * off)));
  float glow = star.y * w.glow * mix(near, 1.0, w.mist) - kLeastGlow;
  if (glow > 0.0) c += w.star * (glow * tunnelClear(d, w, 0.5).y * mix(0.15, 1.0, tunnelClear(w.toStar, w, 0.5).x));
  outColor = vec4(c * inside + vec3(0.25, 0.4, 0.9) * ringGlow, cover * inside);
  if (max(outColor.a, max(outColor.r, max(outColor.g, outColor.b))) < 0.0005) discard;
  float view = -(mView * vec4(V * laneDepth(d, w), 0.0)).z;
  gl_FragDepth = sceneDepthAt(view * 0.999);
}
