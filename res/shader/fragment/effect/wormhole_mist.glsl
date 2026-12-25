#include fragment

#group 3
uniform sampler3D fogNoise; // gen/fog_noise: r smooth, g ridged, b billows, a a second smooth one

#include wormhole_tunnel

/* What fills the opening at the far end of a jump's lane (include/wormhole_tunnel, over
   effect/wormhole_lane's walls): glowing mist with the next system's star in it. It clears from the star
   outward once that system can show. Its light is drawn over the walls' far end too, so no edge
   shows where they meet. Premultiplied: rgb the light, a how much of what lies behind it hides. */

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
    ringGlow = (exp(-pow2(off / 0.05)) + 0.3 * exp(-abs(off) / 0.16)) * (0.25 + opening)
        * smoothstep(0.0, 0.8, w.mouth) * smoothstep(0.0, 0.1, w.width);
  }
  float u = w.ahead <= 0.0 ? 0.0 : throughRing(d, w.aside, w.ahead);
  vec2 n = w.ahead <= 0.0 ? vec2(1.0, 0.0) : d.xy * (w.ahead / max(d.z, 1e-4)) - w.aside;
  n /= max(length(n), 1e-4);
  float cover = 0.0;
  vec3 c = vec3(0.0);
  if (u < 1.9) {
    vec4 a = tunnelNoise(vec3(n * u * 1.3, w.s * 0.05 + 3.0), 0.02 * max(w.ahead, 1.0));
    float gone = 2.3 * (1.0 - w.mist);
    // Whole up to the walls' end, then thinning unevenly over them.
    cover = (1.0 - smoothstep(1.0, 1.35 + 0.5 * a.x, u)) * smoothstep(gone - 0.6, gone, u + 0.5 * a.x);
    c = farMist(w, u, n) * cover;
  }
  vec2 star = farStar(d, w);
  float disc = star.x * cover;
  c = c * (1.0 - disc) + w.star * (disc * 9.0 + star.y * w.glow);
  // The rim of the opening, where the light of all round it gathers.
  float rim = 0.0;
  if (u < 2.0) {
    float uneven = tunnelNoise(vec3(n * 0.9, w.s * 0.04 + 5.0), 0.02 * max(w.ahead, 1.0)).x;
    rim = exp(-pow2((u - 1.0 - 0.12 * uneven) / 0.16)) * smoothstep(0.25, 0.8, uneven) * smoothstep(0.3, 2.5, w.ahead);
  }
  c += (vec3(0.07, 0.10, 0.24) + 0.08 * w.star) * rim;
  outColor = vec4(c * inside + vec3(0.25, 0.4, 0.9) * ringGlow, cover * inside);
  if (max(outColor.a, max(outColor.r, max(outColor.g, outColor.b))) < 0.0005) discard;
  float view = -(mView * vec4(V * laneDepth(d, w), 0.0)).z;
  gl_FragDepth = sceneDepthAt(view * 0.999);
}
