#include fragment
#include math
#include space_fog
#include travel_palette

/* -- The travel drive's glow round a ship under way ------------------------------
   Up to sixteen volumes (TravelSheathSystem): ships, each wrapped in glowing
   gas, and the traces drives leave, marched per pixel at a share of the resolution after everything is
   drawn; light/travel_apply puts it over the picture (a depth-aware upsample,
   so it stays sharp against the hulls). A ship's hull, drawn before, hides the
   glow behind it. The cost is kept down without changing the picture: only the
   pixels whose ray crosses a cylinder round a ship's gas are marched, in steps
   of `march.x` hull radii (at most the ship's own budget, fewer for a ship
   small on screen), longer through empty space (`march.y`), stopping once the
   gas hides what lies behind it; the hull fields are one texture (Shared/
   Helpers/HullFieldAtlas) whose one read gives the distance and the normal;
   the noise is a texture too (`noiseTex`, 64^3 lattice values, four fields in
   its channels), smooth value noise in one filtered read. With `march.z` at 0
   or 1 only that half of the pixels (a checkerboard) is marched this frame;
   the others keep last frame's (`prevVolume`). `style` picks the volume's shape:

     1 cloud   plasma round the hull from a fine point ahead of the nose,
               billowing out down the wake, its wisps streaming back as round a
               body in a wind tunnel: the hull's distance field (Shared/Helpers/
               HullField) bends their flow along its surface and keeps the gas
               out of it, and they curl into swirls where the flow leaves its
               edges and behind the stern; patches of the drive's colours over
               a deep blue-violet, white where thick
     2 cone    a bow shock: a thin, bright shell opening back from a point just
               ahead of the nose, streaked along its length and fading behind
               the ship, with a faint glow inside it

   Behind the cloud a residual (`march.w` long) trails off: the gas the ship
   leaves behind, a sparse wake of its densest wisps widening and thinning out.
   A volume can also have no hull (`hullSpan.w` 0): the cocoon left hanging
   where a ship jumped or dropped out, dissolving; or be a drive's path
   (`hullSpan.w` -1): the faint thread of gas left along the line it flew.
   Through both, fine bright streaks race back along the ship. The cloud can
   also be a cocoon round the whole hull (`ball`): while the drive charges it
   gathers so, and at the jump it collapses into the spear. As the drive drops
   out (`dissolve`) the gas slows down with the ship and comes to rest round it,
   tearing into wisps, spreading and fading.

   Everything is worked in the hull's mesh space (x right, y up, z toward the
   tail), in its radius.

   out.rgb: the glow's light; out.a: how much of what lies behind it shows.
----------------------------------------------------------------------------- */

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    float time;          // seconds (wrapped)
    float style;         // 1 cloud, 2 cone
    int volumeCount;
    float debug;         // 1: show the hull fields (red inside a hull, green near one) instead
    vec4 march;          // x a step (hull radii), y a step through empty space (steps), z the checkerboard half marched this frame (-1: all), w the residual's length (half lengths)
    vec4 atlasSize;      // xyz the hull field atlas's size (cells)
    vec4 fieldRange;     // x the lowest distance a field holds (radii), y its span; z the residual's density
    vec4 hullPos[16];     // camera-relative origin of the hull's mesh, w the mesh's scale
    vec4 hullFwd[16];     // its forward, w a seed
    vec4 hullUp[16];      // its up, w the most steps its gas takes
    vec4 hullSpan[16];    // x the hull's middle along z, y its half length, z its radius (mesh units), w its field's cells along z
    vec4 fieldLo[16];     // the field's corner, mesh space; w the hull's middle along x
    vec4 fieldHi[16];     // its far corner; w the hull's middle along y
    vec4 fieldSlot[16];   // xy where its slot starts in the atlas (cells), zw its cells along x and y
    vec4 volumeLook[16];  // x strength (0..1), y stretch (half lengths, the snap in), z dissolve (0..1), w ball (0..1)
};

#group 3
uniform sampler2D texDepth;
uniform sampler3D fieldAtlas;
uniform sampler3D noiseTex;
uniform sampler2D prevVolume;

// Smooth value noise, four independent fields (one a channel), in one filtered read: the lattice
// values are the texture's texels, and smoothing the read point within its cell makes the
// hardware's linear filter the smooth step between them.
vec4 noise4(vec3 q) {
  vec3 p = floor(q), f = fract(q);
  f = f * f * (3.0 - 2.0 * f);
  return textureLod(noiseTex, (p + f + 0.5) / 64.0, 0.0);
}

// Two octaves: the wisps' shape.
float fbm2(vec3 q, float seed) {
  return 0.62 * noise4(q + seed).r + 0.38 * noise4(q * 2.3 + seed).g;
}

// Hull k's outward normal at mesh-space `lp` (xyz) and its signed distance there (w, radii): one
// read of its field in the atlas; far from it outside the field.
vec4 hullNormal(int k, vec3 lp) {
  vec3 lo = fieldLo[k].xyz, hi = fieldHi[k].xyz;
  float far = fieldRange.x + fieldRange.y;
  // A volume with no hull (the cloud left behind where a ship jumped out) has no field.
  if (hullSpan[k].w < 0.5) return vec4(0.0, 0.0, 0.0, far);
  vec3 cells = vec3(fieldSlot[k].zw, hullSpan[k].w);
  vec3 c = (lp - lo) / (hi - lo) * cells;
  if (any(lessThan(c, vec3(0.0))) || any(greaterThan(c, cells))) return vec4(0.0, 0.0, 0.0, far);
  vec3 at = vec3(fieldSlot[k].xy, 0.0) + clamp(c, vec3(0.5), cells - 0.5);
  vec4 t = textureLod(fieldAtlas, at / atlasSize.xyz, 0.0);
  vec3 n = t.xyz * 2.0 - 1.0;
  float l = length(n);
  return vec4(l > 1e-4 ? n / l : vec3(0.0), t.w * fieldRange.y + fieldRange.x);
}

// The cloud at mesh-space `lp`: density and how white-hot; density -1 outside its shape. `u` is along the hull (half lengths, +
// toward the nose), `x`, `y` across it and `rho` the distance from its axis (radii). Its shape is a
// pointed skin round the hull widening down the wake; its wisps are carried along the flow round
// the hull, which its distance field bends along the surface (and the gas never fills the hull).
vec2 cloud(int k, vec3 lp, float u, float x, float y, float rho, float stretch, float dissolve, float ball, float seed) {
  float R = hullSpan[k].z, Lr = hullSpan[k].y / R;
  float tip = 1.18;
  float tail = -1.8 - stretch;
  // The spear: a pointed skin, from a sharp tip just ahead of the nose widening slowly down the
  // hull's taper, as wide as the hull along it, billowing wider down the wake (radius in hull radii).
  // Behind the hull the gas is no rigid shape: its axis wanders sideways further down the wake, and
  // its edge billows in and out, the billows streaming back with the gas and changing as they go.
  float aft = smoothstep(0.2, -1.6, u);
  vec2 off = vec2(0.0);
  float billow = 0.0;
  if (aft > 0.0 && ball < 1.0 && u > tail - march.w) {
    float down = -u * Lr;
    off = (noise4(vec3(down * 0.07 - time * 0.9, seed * 3.1, 7.0 + time * 0.13)).rg - 0.5) * 2.2 * aft * aft;
    float a = atan(y - off.y, x - off.x);
    billow = (noise4(vec3(cos(a) * 1.4, sin(a) * 1.4, down * 0.11 + time * 2.2) + seed * 2.0).r - 0.5)
           * 2.0 * aft;
  }
  float rhoW = length(vec2(x, y) - off);
  float spear = 0.0;
  if (u <= tip && u >= tail) {
    float back = clamp((tip - u) / (tip - tail), 0.0, 1.0);
    float front = clamp((tip - u) / 1.1, 0.0, 1.0);
    float skin = 1.1 * pow(front, 0.75) * (1.0 - 0.25 * (1.0 - front)) + 1.6 * smoothstep(0.0, -1.8 - stretch, u);
    skin *= (1.0 + dissolve * 1.2) * (1.0 + 0.55 * billow);
    float width = (0.25 + 0.9 * back) * (1.0 + dissolve) * (1.0 + 0.3 * billow);
    float hug = (rhoW - skin) / width;
    spear = exp(-max(hug, -1.5 * (1.0 - back)) * max(hug, 0.0) - 0.15 * max(-hug, 0.0))
          * smoothstep(tail, tail + 1.2, u) * pow(1.0 - back, 0.8);
  }
  // The cocoon: round the whole hull, a little past its nose and tail and a few of its radii off it,
  // densest against it, spreading as it thins out.
  float spread = 1.0 + 0.5 * dissolve;
  float dc = length(vec3(x / (2.2 * spread), y / (2.2 * spread), u * Lr / ((Lr + 1.4) * spread)));
  // Thinner than the spear: a ray crosses more of it.
  float round = ball > 0.0 ? 0.26 * smoothstep(1.0, 0.25, dc) : 0.0;
  // The residual: the gas the ship leaves behind, a sparse wake carrying on from the spear's end,
  // widening and thinning out over `march.w` half lengths.
  float residual = 0.0;
  float rEnd = tail + 1.2;
  if (march.w > 0.0 && u < rEnd && u > rEnd - march.w) {
    float s = (rEnd - u) / march.w;
    float rw = (2.4 + 1.2 * s) * (1.0 + 0.5 * billow);
    residual = fieldRange.z * exp(-2.0 * (rhoW * rhoW) / (rw * rw)) * pow(1.0 - s, 1.5)
             * smoothstep(rEnd, rEnd - 0.8, u);
  }
  float shell = mix(max(spear, residual), round, ball);
  if (shell < 0.02) return vec2(-1.0, 0.0);

  // The flow: straight back (+z), bent along the hull near it, a little pushed off where it meets
  // the hull head on; none of it inside the hull.
  vec4 nd = hullNormal(k, lp);
  vec3 n = nd.xyz;
  float sd = nd.w;
  if (sd < -0.02) return vec2(-1.0, 0.0);
  vec3 v = vec3(0.0, 0.0, 1.0);
  float near = exp(-max(sd, 0.0) / 0.5);
  float into = dot(v, n);
  if (into < 0.0) v = normalize(v - n * into * near + n * (-into) * 0.35 * near);
  // Swirls: where the flow leaves the hull (its downstream faces) and behind the stern.
  // A ball roils all through.
  float leave = near * smoothstep(0.0, 0.7, into) + smoothstep(-0.6, -1.3, u) * exp(-rho * 0.6) + 0.7 * ball;
  if (leave > 0.02) {
    vec3 cur = noise4(lp / R * 0.9 + seed + time * 0.4).rgb - 0.5;
    v = normalize(v + (cross(n + vec3(0.0, 0.0, 0.2), cur) * 2.4 + cur * 0.8) * leave);
  }

  // The wisps, drawn out along the ship and carried along the flow: two lookups half a period
  // apart, each drifting with the flow from its own start, fading as the other takes over.
  const float PERIOD = 1.4;
  // As the drive drops out the gas slows down with the ship: its stream comes to rest.
  float speed = (2.6 + 1.2 * near) * (1.0 - 0.9 * dissolve);
  float p0 = fract(time / PERIOD), p1 = fract(time / PERIOD + 0.5);
  vec3 sq = vec3(1.7, 1.7, 0.16 * Lr);
  vec3 q = vec3(x, y, -u) * sq;
  vec3 vq = v * sq / vec3(1.0, 1.0, Lr);
  vec3 w0 = q - vq * p0 * PERIOD * speed, w1 = q - vq * p1 * PERIOD * speed + 19.0;
  float nf = mix(fbm2(w0, seed), fbm2(w1, seed), abs(1.0 - 2.0 * p0));
  // Clumps of brighter gas with dark gaps between them, drifting back more slowly.
  float clumps = noise4(vec3(x * 0.5, y * 0.5, -u * Lr * 0.08 + time * 1.2) + 31.0 + seed).a;
  // Sparser in the residual: only its densest wisps are left.
  float behind = smoothstep(rEnd, rEnd - 1.5, u);
  float wisps = smoothstep(0.3 + 0.4 * dissolve + 0.12 * behind, 0.72, nf + 0.2 * leave)
              * smoothstep(0.32 + 0.1 * behind, 0.7, clumps);
  float d = 2.2 * shell * wisps * smoothstep(-0.02, 0.06, sd);
  // The tip: a small hot point where the gas parts ahead of the nose (none on the ball).
  float cap = exp(-pow((u - tip + 0.08) / 0.08, 2.0)) * exp(-rho * 5.0) * (1.0 - ball);
  d += cap * 0.8;
  float hot = (smoothstep(0.8, 1.4, d) + 0.3 * leave * wisps) * (1.0 - 0.7 * ball) + cap * 0.4;
  return vec2(d * (1.0 - dissolve), hot);
}

// A drive's path (a volume with `hullSpan.w` -1): the faint thread of gas a ship leaves along the
// line it flew, from where its drive engaged (u -1) to where it is or dropped out (u +1), each end
// as old as `ageA`, `ageB` say (0 fresh .. 1 gone): wandering a little, spreading and thinning out
// as it ages, its wisps drawn out along it.
vec2 trail(int k, float u, float x, float y, float ageA, float ageB, float seed) {
  if (abs(u) > 1.0) return vec2(-1.0, 0.0);
  float Lr = hullSpan[k].y / hullSpan[k].z;
  float age = mix(ageA, ageB, u * 0.5 + 0.5);
  if (age >= 1.0) return vec2(-1.0, 0.0);
  float along = u * Lr;
  float w = 0.6 + 2.0 * sqrt(age);
  vec2 off = (noise4(vec3(along * 0.015, seed * 2.3, 3.0 + time * 0.01)).rg - 0.5) * (1.0 + 3.0 * age);
  vec2 q = vec2(x, y) - off;
  float r2 = dot(q, q);
  if (r2 > 4.0 * w * w) return vec2(-1.0, 0.0);
  float core = exp(-2.0 * r2 / (w * w));
  float n = 0.6 * noise4(vec3(q * 0.7, along * 0.04 + time * 0.03) + seed).r
          + 0.4 * noise4(vec3(q * 1.6, along * 0.11) + seed * 1.7).g;
  float wisps = smoothstep(0.38 + 0.2 * age, 0.78, n);
  float ends = smoothstep(1.0, 0.985, abs(u));
  float d = 0.12 * core * wisps * ends * (1.0 - age) * (1.0 - age);
  return vec2(d, 0.15 * core * wisps * (1.0 - age));
}

vec2 cone(float u, float x, float y, float rho, float stretch, float dissolve, float seed) {
  float tip = 1.3;
  float s = tip - u;                  // half lengths behind the tip
  float reach = 3.2 + stretch;
  if (s < 0.0 || s > reach) return vec2(-1.0, 0.0);
  float shock = 1.15 * sqrt(2.2 * s) * (1.0 + dissolve * 0.8);
  float thick = 0.12 + 0.22 * s;
  float off = (rho - shock) / thick;
  float shell = exp(-off * off);
  // Streaked along its length: fine around, long along, streaming back.
  float a = atan(y, x);
  vec2 ring = vec2(cos(a), sin(a)) * 7.0;
  float n = noise4(vec3(ring, s * 0.8 + time * 4.0) + seed).b;
  float streak = 0.35 + 0.9 * smoothstep(0.45, 0.85, n);
  float fade = exp(-s * 0.75) * smoothstep(reach, reach * 0.6, s);
  float inner = 0.1 * exp(-rho * 0.8) * exp(-s * 1.2);
  float d = (shell * streak + inner) * fade;
  d *= 1.0 - smoothstep(0.0, 1.0, dissolve) * smoothstep(0.3, 0.7, n);
  float hot = exp(-s * 2.5) + shell * smoothstep(0.75, 0.95, n) * 0.6;
  return vec2(d * (1.0 - 0.7 * dissolve), hot);
}

// The gas's colour at mesh-space `lp`: patches of the drive's palette (include/travel_palette),
// blended smoothly from one to the next and drifting back with the gas, over its deep blue-violet.
vec3 gasColor(vec3 lp, float R, float seed) {
  float h = noise4(lp / R * vec3(0.45, 0.45, 0.18) + vec3(0.0, 0.0, -time * 0.9) + seed * 5.0).b;
  float x = clamp(h * 1.25 - 0.1, 0.0, 0.999) * 6.0;
  float i = floor(x);
  vec3 a = travelColor((i + 0.5) / 6.0), b = travelColor((min(i + 1.0, 5.0) + 0.5) / 6.0);
  vec3 patch = mix(a, b, smoothstep(0.0, 1.0, fract(x))) * 0.8;
  return mix(vec3(0.22, 0.3, 1.0), patch, 0.7);
}

// The fine streaks racing back through the gas: long along the ship, a hair across.
float streaks(float u, float x, float y, float Lr, float seed) {
  float a = atan(y, x);
  vec2 ring = vec2(cos(a), sin(a)) * 26.0;
  float n = noise4(vec3(ring, u * Lr * 0.25 + time * 9.0) + seed * 3.0).a;
  return smoothstep(0.86, 0.97, n);
}

void main() {
  // The checkerboard: the half not marched this frame keeps last frame's.
  if (march.z >= 0.0) {
    ivec2 px = ivec2(gl_FragCoord.xy);
    if (((px.x + px.y) & 1) != int(march.z)) {
      outColor = texelFetch(prevVolume, px, 0);
      return;
    }
  }
  vec3 V = normalize(worldDir);
  float depth = texelFetch(texDepth, fogDepthPixel(uv, textureSize(texDepth, 0)), 0).x;
  float dist = (depth <= 0.0 || depth >= 0.5 * farPlane) ? 1e30 : depth;
  float jitter = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));

  vec3 light = vec3(0.0);
  float T = 1.0;
  for (int k = 0; k < 16; k++) {
    if (k >= volumeCount) break;
    vec3 o = hullPos[k].xyz;
    float scale = hullPos[k].w;
    vec3 F = hullFwd[k].xyz;
    float seed = hullFwd[k].w;
    vec3 U = hullUp[k].xyz;
    vec3 Rt = cross(F, U);
    float zc = hullSpan[k].x, Lm = hullSpan[k].y, Rm = hullSpan[k].z;
    float Lr = Lm / Rm;
    float strength = volumeLook[k].x;
    bool isTrail = hullSpan[k].w < -0.5;
    float stretch = isTrail ? 0.0 : min(volumeLook[k].y, 2.0);
    float dissolve = isTrail ? 0.0 : volumeLook[k].z;
    // A cylinder round the gas along the hull's axis (world units): from the end of its wake to just
    // ahead of its nose, as wide as the gas gets; the ray is marched only where it crosses it.
    float spreadOut = 1.0 + 0.6 * dissolve;
    float front = (style < 1.5 ? max(1.35, (Lr + 1.5) / Lr) : 1.4) * Lm * spreadOut;
    float rear = ((style < 1.5 ? 1.8 + max(march.w - 1.2, 0.0) : 3.2) + stretch) * Lm;
    float radius = (style < 1.5 ? (march.w > 0.0 ? 6.0 : 4.6) : 5.5) * Rm * spreadOut * scale;
    vec3 middle = o + (Rt * fieldLo[k].w + U * fieldHi[k].w - F * zc) * scale;
    vec3 c0 = middle + F * (0.5 * (front - rear)) * scale;
    float halfLen = 0.5 * (front + rear) * scale;
    if (isTrail) {
      // A path can be far longer than the view reaches: its origin is its point nearest the eye,
      // and only a stretch round that is marched (the rest is too thin to see; and its far middle
      // would lose the cylinder's test to rounding).
      c0 = o;
      halfLen = min(Lm, 300.0 * Rm) * scale;
      radius = 8.0 * Rm * scale;
    }
    vec3 oc = -c0;
    float card = dot(F, V), caoc = dot(F, oc);
    float A = 1.0 - card * card;
    float Bq = dot(oc, V) - caoc * card;
    float Cq = dot(oc, oc) - caoc * caoc - radius * radius;
    float t0 = 0.0, t1 = dist;
    if (A > 1e-6) {
      float disc = Bq * Bq - A * Cq;
      if (disc <= 0.0) continue;
      float h = sqrt(disc);
      t0 = max(t0, (-Bq - h) / A);
      t1 = min(t1, (-Bq + h) / A);
    } else if (Cq > 0.0) continue;
    if (abs(card) > 1e-6) {
      float s0 = (-halfLen - caoc) / card, s1 = (halfLen - caoc) / card;
      t0 = max(t0, min(s0, s1));
      t1 = min(t1, max(s0, s1));
    } else if (abs(caoc) > halfLen) continue;
    if (t1 <= t0) continue;
    // Steps of `march.x` hull radii, at most the ship's budget; longer through empty space.
    float budget = hullUp[k].w;
    int steps = int(clamp((t1 - t0) / (march.x * Rm * scale), 4.0, budget));
    float dt = (t1 - t0) / float(steps);
    float sigma = 0.6 / (Rm * scale);
    float t = t0 + jitter * dt;
    for (int i = 0; i < 40; i++) {
      // Done once through, or once the gas hides what lies behind it.
      if (t >= t1 || float(i) >= budget || T < 0.03) break;
      vec3 d = V * t - o;
      // Mesh space: x right, y up, z toward the tail.
      vec3 lp = vec3(dot(d, Rt), dot(d, U), -dot(d, F)) / scale;
      if (debug > 0.5) {
        float sdd = hullNormal(k, lp).w;
        if (sdd < 0.0) light += T * vec3(0.4, 0.0, 0.0);
        else if (sdd < 0.3) light += T * vec3(0.0, 0.08, 0.0);
        t += dt;
        continue;
      }
      float u = (zc - lp.z) / Lm;
      float x = (lp.x - fieldLo[k].w) / Rm, y = (lp.y - fieldHi[k].w) / Rm;
      float rho = length(vec2(x, y));
      vec2 g = isTrail ? trail(k, u, x, y, volumeLook[k].y, volumeLook[k].z, seed)
             : style < 1.5 ? cloud(k, lp, u, x, y, rho, stretch, dissolve, volumeLook[k].w, seed)
                           : cone(u, x, y, rho, stretch, dissolve, seed);
      // Outside the gas's shape (or inside the hull) the next step is longer; in a gap between
      // its wisps it is not, so no wisp is stepped over.
      if (g.x < 0.0) {
        t += dt * march.y;
        continue;
      }
      t += dt;
      if (g.x <= 1e-4) continue;
      float s = isTrail ? 0.0 : streaks(u, x, y, Lr, seed) * (1.0 - dissolve);
      vec3 base = style < 1.5 ? gasColor(lp, Rm, seed) : mix(vec3(0.45, 0.65, 1.1), gasColor(lp, Rm, seed), 0.4);
      vec3 col = mix(base, vec3(1.0, 1.05, 1.2), clamp(g.y, 0.0, 1.0)) + vec3(1.2, 1.3, 1.5) * s * 1.5;
      float a = 1.0 - exp(-sigma * g.x * dt);
      light += T * a * col * strength;
      T *= 1.0 - 0.35 * a;
    }
  }
  outColor = vec4(light, T);
}
