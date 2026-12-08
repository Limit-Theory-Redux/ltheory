#ifndef include_storm
#define include_storm

/* -- The ion storms, at a point ---------------------------------------------------------
   The clouds of Modules/Weather's storms and the light they send toward the eye,
   for the passes that hold them: light/fog_fill (per froxel) and light/fog_detail
   (per pixel, for the detail the froxels can't hold).

   A storm is a cluster of lobes (a broad base, shoulders, towers rising toward
   the star, an anvil on the tallest) in a sphere, filled with billowing lumps
   dense with crisp cauliflower skins, ragged at its edge; its outer fringe thins
   out, so what lies behind shows faintly through it. Seen from inside, its
   cores open into pockets, thinner and brighter round darker walls. Like a cumulus it is lit from outside: its lumps' skins glow in its own colour and catch the
   star's light on the side facing the star, while their cores, buried under the
   cloud around them, stay dark; its shaded bases are a deeper blue-violet, its
   lit tops near white. Charged streaks run through it, lightning flickers
   inside it now and then, and a strike lights the cloud round it.

   The includer declares, before including it (after include/nebula, for
   noiseAt): storms, stormLook, stormStrike, stormTint, lightningColor, stormSun,
   lightDir, lightColor and time.

     stormCloud(q, seed, fine, wisps, pockets)
                                       the cloud at q in the storm's unit sphere
     stormCharge(q, seed, fine)        its charged streaks
     stormMedia(k, p, footprint, vis, light, sigma)
                                       storm k at camera-relative p: light sent
                                       toward the eye and extinction, both per
                                       world unit; false outside its cloud
     stormShade, stormLight            its steps, for a caller that shades one
                                       point twice (light/fog_detail)
----------------------------------------------------------------------------- */

// The storm's frame: up toward the star (its towers rise into the light), its
// sides turned by its seed
void stormFrame(float seed, out vec3 U, out vec3 S, out vec3 W) {
  U = lightDir;
  vec3 s0 = normalize(cross(U, abs(U.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  vec3 w0 = cross(U, s0);
  float a = seed * 2.399;
  S = cos(a) * s0 + sin(a) * w0;
  W = cross(U, S);
}

float stormHash(float n) {
  return fract(sin(n) * 43758.5453);
}

// One lobe (an ellipsoid, centre c and radii r in the storm's frame) at l
void stormLobe(vec3 l, vec3 c, vec3 r, inout float best, inout vec3 bestC) {
  vec3 e = (l - c) / r;
  float b = 1.0 - dot(e, e);
  if (b > best) {
    best = b;
    bestC = c;
  }
}

// The storm's body at q (its unit sphere), 1 at a lobe's centre, 0 at its skin,
// below outside: a broad base, shoulders round it, a tall tower and a lower one
// rising toward the star, an anvil spread on the tall one's top, each storm's
// its own (its seed). `centre` the centre of the lobe q lies deepest in.
float stormBody(vec3 q, float seed, out vec3 centre) {
  vec3 U, S, W;
  stormFrame(seed, U, S, W);
  // x, z the sides, y up; the lobes laid out to fill the sphere
  vec3 l = vec3(dot(q, S), dot(q, U), dot(q, W)) / 1.12;
  float best = -1e9;
  vec3 c = vec3(0.0);
  stormLobe(l, vec3(0.0, -0.25, 0.0), vec3(0.78, 0.42, 0.78), best, c);
  for (int i = 0; i < 3; i++) {
    float h = stormHash(seed * 7.13 + float(i) * 3.7);
    float a = 6.2832 * stormHash(seed * 3.1) + float(i) * 2.1 + h;
    float r = 0.3 + 0.1 * h;
    stormLobe(l, vec3(0.42 * cos(a), -0.05 + 0.15 * h, 0.42 * sin(a)), vec3(r), best, c);
  }
  float b = 6.2832 * stormHash(seed * 5.3 + 1.0);
  vec2 tall = 0.15 * vec2(cos(b), sin(b));
  stormLobe(l, vec3(tall.x, 0.32, tall.y), vec3(0.3, 0.5, 0.3), best, c);
  stormLobe(l, vec3(-0.27 * cos(b + 0.8), 0.16, -0.27 * sin(b + 0.8)), vec3(0.28, 0.38, 0.28), best, c);
  stormLobe(l, vec3(tall.x * 1.6, 0.72, tall.y * 1.6), vec3(0.36, 0.11, 0.36), best, c);
  centre = (c.x * S + c.y * U + c.z * W) * 1.12;
  return best;
}

// The cloud at q (the storm's own space: the unit sphere), 0..1: its body (stormBody) filled
// with big lumps folded by finer ones, churning, thinning out to the edge, torn into wisps at
// the finest scale. `fine` is the
// froxel's size in the storm's radii: noise finer than it gives its mean. `wisps` false
// leaves the wisps out (the probes toward the star: their shade is soft anyway).
float stormCloud(vec3 q, float seed, float fine, bool wisps, float pockets) {
  if (dot(q, q) >= 1.0) return 0.0;
  vec3 centre;
  float body = stormBody(q, seed, centre);
  // The large forms reach at most this far past a lobe's skin
  if (body <= -0.3) return 0.0;
  vec3 drift = vec3(0.07, 0.03, -0.05) * time;
  vec3 so = vec3(seed, seed * 0.73 + 17.0, seed * 1.37 + 31.0);
  vec3 w = q * 2.0 + drift + seed;
  vec4 warp = noiseAt(q * 3.1 + so, fine * 3.1);
  w += 0.35 * vec3(warp.r, warp.a, warp.g);
  // Cauliflower lumps: the smooth noise folded with the billows
  vec4 lumps = noiseAt(w, fine * 2.0);
  float n = 0.72 * mix(lumps.r, lumps.b, 0.55) + 0.28 * noiseAt(w * 2.7 - drift, fine * 5.4).a;
  // A ragged silhouette: the large forms eat into the lobes' edges
  float edge = body - 0.35 * (warp.a - 0.5) - 0.25 * (lumps.a - 0.5);
  float d = smoothstep(0.46, 0.56, n * (0.55 + 0.6 * body) + 0.22 * body) * smoothstep(0.0, 0.3, edge);
  // The outer fringe thins out (the stars and what lies behind show faintly through it)
  d *= mix(0.2, 1.0, smoothstep(0.05, 0.55, body));
  if (!wisps) return d * mix(1.0, 0.45, 0.6 * (1.0 - d));
  // Pockets deep inside (thinner and so brighter, round denser darker walls), at
  // the scale one sees across inside the storm, as much as `pockets` (0..1)
  if (pockets > 0.0) {
    float pocket = noiseAt(w * 3.5 - drift * 1.5 + 11.0, fine * 7.0).b;
    d *= mix(1.0, mix(0.3, 1.0, smoothstep(0.3, 0.65, pocket)), pockets * smoothstep(0.5, 0.8, body));
  }
  // Cauliflower: small billows eat into the lumps' skins (hardly into their cores)
  float bumps = noiseAt(w * 9.0 + drift * 2.0, fine * 18.0).b;
  d = clamp((d - 0.6 * (1.0 - bumps) * (1.0 - d)) / max(1.0 - 0.6 * (1.0 - bumps) * (1.0 - d), 0.1), 0.0, 1.0);
  // Wisps: what is left of the edges torn in streaks
  float wisp = smoothstep(0.2, 0.7, noiseAt(w * vec3(31.0, 11.0, 31.0) + drift * 5.0, fine * 62.0).r);
  return d * mix(1.0, wisp, 0.6 * (1.0 - d));
}

// Charge through the storm, 0..1: filaments along the ridged noise's creases (ion
// streaks), where the cloud glows in the lightning's colour.
float stormCharge(vec3 q, float seed, float fine) {
  vec4 n = noiseAt(q * 1.6 + seed + vec3(0.0, 0.02, 0.0) * time, fine * 1.6);
  return smoothstep(0.62, 0.86, n.g) * smoothstep(0.35, 0.65, n.a);
}

// What lights the point q (its own space) of storm k, for a footprint `fine` of its
// radii across, under the star's light `vis` (past the bodies): x the star's light
// past the lumps toward it, y how bare it lies under the cloud around it (1 bare,
// toward 0 buried), z its charge.
vec3 stormShade(int k, vec3 q, float fine, float vis) {
  float seed = stormLook[k].y;
  // stormLook.x: the depth across the middle
  float sigmaR = stormLook[k].x / 2.0;
  // The probes are soft: the finest noise gives its mean
  float probeFine = max(fine, 0.07);
  // Two probes toward the star: the lump's own shade, and the lumps beyond it
  float nearD = stormCloud(q + lightDir * 0.06, seed, probeFine, false, 0.0);
  float farD = stormCloud(q + lightDir * 0.25, seed, probeFine, false, 0.0);
  float sun = exp(-1.6 * sigmaR * (nearD * 0.06 + farD * 0.19)) * vis;
  // And one outward, from the centre of its lobe toward the lobe's edge
  vec3 centre;
  stormBody(q, seed, centre);
  vec3 away = q - centre;
  float outD = stormCloud(q + away * inversesqrt(max(dot(away, away), 1e-4)) * 0.18, seed, probeFine, false, 0.0);
  float bare = exp(-sigmaR * 0.18 * outD);
  return vec3(sun, bare, stormCharge(q, seed, fine));
}

// Storm k's cloud of density d (stormCloud) at camera-relative p, lit as `shade`
// (stormShade) says: the light it sends toward the eye and its extinction, both
// per world unit. A lump's skin glows in the storm's colour and its core, under
// the cloud around it, stays dark; the star lights the lumps facing it.
void stormLight(int k, vec3 p, float d, vec3 shade, out vec3 light, out float sigma) {
  float sigmaR = stormLook[k].x / 2.0;
  // Dense lumps with crisp skins (gaps open between them)
  sigma = 1.6 * sigmaR / storms[k].w * d * d;
  float sun = shade.x;
  float skin = shade.y * exp(-sigmaR * 0.18 * d);
  float charge = shade.z;
  // Its own colour: deeper and bluer where the star's light doesn't reach (the
  // bases), the storm's tint where it does
  vec3 tint = mix(stormTint.rgb * vec3(0.45, 0.5, 1.2), stormTint.rgb, sun);
  vec3 own = mix(tint, lightningColor.rgb, 0.75 * charge);
  // The star's light on the lumps, hardly tinted (white-lavender tops)
  vec3 sunTint = mix(vec3(1.0), stormTint.rgb / max(max(stormTint.r, stormTint.g), max(stormTint.b, 1e-3)), 0.25);
  vec3 glow = own * (0.01 + 0.9 * d * skin + 1.2 * charge * d * (0.3 + 0.7 * skin))
            + lightColor * sunTint * stormSun * (0.3 + 2.6 * sun) * sun * d;
  // Now and then lightning flickers deep inside, lighting the cloud round it from
  // within (a beat at a time, somewhere new each beat, dying away)
  vec3 q = (p - storms[k].xyz) / storms[k].w;
  float beat = time * 0.8 + stormHash(stormLook[k].y);
  float n = floor(beat) + stormLook[k].y;
  vec3 at = 0.9 * (vec3(stormHash(n * 1.7), stormHash(n * 2.9 + 1.0), stormHash(n * 4.3 + 2.0)) - 0.5);
  vec3 dq = q - at;
  float flicker = exp(-4.0 * fract(beat)) * step(0.5, stormHash(n * 5.1 + 3.0)) * exp(-dot(dq, dq) / 0.12);
  glow += lightningColor.rgb * 5.0 * flicker * d;
  float flash = stormLook[k].z;
  vec3 sp = p - stormStrike[k].xyz;
  float reach = stormStrike[k].w;
  float lit = flash * exp(-dot(sp, sp) / (reach * reach));
  light = sigma * (glow + lightningColor.rgb * (lit * 12.0 + flash * 0.5));
}

// How much of storm k's inner pockets to show: only with the eye inside it (from
// outside they would only mottle its skin)
float stormPockets(int k) {
  return 1.0 - smoothstep(0.8, 1.0, length(storms[k].xyz) / storms[k].w);
}

// Storm k at camera-relative p, for a footprint (world units) across, under the
// star's light `vis`: the light it sends toward the eye and its extinction, both
// per world unit. False where p is outside its cloud.
bool stormMedia(int k, vec3 p, float footprint, float vis, out vec3 light, out float sigma) {
  light = vec3(0.0);
  sigma = 0.0;
  float R = storms[k].w;
  vec3 q = (p - storms[k].xyz) / R;
  if (dot(q, q) >= 1.0) return false;
  float fine = footprint / R;
  float d = stormCloud(q, stormLook[k].y, fine, true, stormPockets(k));
  if (d <= 0.0) return false;
  stormLight(k, p, d, stormShade(k, q, fine, vis), light, sigma);
  return true;
}

#endif
