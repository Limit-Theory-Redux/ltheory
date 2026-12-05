#include fragment
#include math
#include space_fog
#include travel_palette

/* -- The travel drive's glow round a ship under way ------------------------------
   Up to eight ships (TravelSheathSystem), each wrapped in a volume of glowing
   gas, marched per pixel at a share of the resolution after everything is
   drawn; light/drive_gas_apply puts it over the picture (a depth-aware upsample,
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

     1 cloud   plasma sheathing the hull, its shape the hull's own: the
               hull's distance field (Shared/Helpers/HullField) sets how far
               the gas lies off its surface, thin at the nose and thickening
               down the hull into the wake, bends the flow of its wisps along
               the surface as round a body in a wind tunnel and keeps the gas
               out of it, and they curl into swirls where the flow leaves its
               edges and behind the stern; patches of the drive's colours over
               a deep blue-violet, white where thick
     2 cone    a bow shock: a thin, bright shell opening back from a point just
               ahead of the nose, streaked along its length and fading behind
               the ship, with a faint glow inside it

   Behind the cloud a residual (`march.w` long) trails off: the gas the ship
   leaves behind, a sparse wake of its densest wisps widening and thinning out.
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
    vec4 hullPos[12];     // camera-relative origin of the hull's mesh, w the mesh's scale
    vec4 hullFwd[12];     // its forward, w a seed
    vec4 hullUp[12];      // its up, w the most steps its gas takes
    vec4 hullSpan[12];    // x the hull's middle along z, y its half length, z its radius (mesh units), w its field's cells along z
    vec4 fieldLo[12];     // the field's corner, mesh space; w the hull's middle along x
    vec4 fieldHi[12];     // its far corner; w the hull's middle along y
    vec4 fieldSlot[12];   // xy where its slot starts in the atlas (cells), zw its cells along x and y
    vec4 volumeLook[12];  // x strength (0..1), y stretch (half lengths, the snap in), z dissolve (0..1), w ball (0..1)
    vec4 volumeShape[12]; // x the ship's size (0 a fighter's .. 1 a capital ship's), y the gas's density (x the shape's); a trail's: x its width (ship radii), y its density, z its bounds' radius (world units)
    vec4 space;          // xyz the eye's place in space cells, wrapped to the noise's period; w a cell's inverse size (world units)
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
  // Its size sets how full it is: a small ship's sheath is thin and its wake long, thin and fast; a
  // big ship's fuller, with heavy billows and a wider, shorter, slower wake.
  float size = volumeShape[k].x;
  float tail = -1.8 - stretch;
  float wakeLen = march.w * mix(1.3, 0.7, size);
  // The hull decides its shape: the gas is a sheath round the hull's own surface (its distance
  // field), thin at the nose, so its tip is the nose's own shape, and thickening down the hull and
  // past its stern into the wake.
  vec4 nd = hullNormal(k, lp);
  vec3 n = nd.xyz;
  float sd = nd.w;
  if (sd < -0.02) return vec2(-1.0, 0.0);
  // Its edge is no rigid shape: it billows in and out all along, gently at the nose and more down
  // the wake, the billows streaming back with the gas; behind the hull its axis wanders sideways.
  float aft = smoothstep(1.1, -1.4, u);
  vec2 off = vec2(0.0);
  float billow = 0.0;
  if (ball < 1.0 && u > tail - wakeLen) {
    float down = -u * Lr;
    off = (noise4(vec3(down * 0.07 - time * 0.9, seed * 3.1, 7.0 + time * 0.13)).rg - 0.5) * 2.2
        * smoothstep(-0.8, -2.0, u);
    float a = atan(y - off.y, x - off.x);
    billow = (noise4(vec3(cos(a) * 1.4, sin(a) * 1.4, down * 0.11 + time * mix(2.6, 1.6, size)) + seed * 2.0).r - 0.5)
           * mix(1.2, 2.0, size) * (0.25 + 0.75 * aft);
  }
  float rhoW = length(vec2(x, y) - off);
  float spear = 0.0;
  if (u >= tail) {
    // How far down the hull and wake (0 the nose .. 1 the wake's usual end; the snap in only
    // lengthens it).
    float down = clamp((1.05 - u) / 2.85, 0.0, 1.0);
    float thick = (mix(0.35, 0.5, size) + mix(1.4, 2.2, size) * down * down)
                * (1.0 + 0.5 * billow) * (1.0 + 1.2 * dissolve);
    // Lifting off the surface: none against the hull itself (it stays readable through the gas),
    // densest a little off it.
    float lift = max(sd, 0.0);
    spear = (1.0 - exp(-lift / 0.12)) * exp(-lift / max(thick, 0.05)) * smoothstep(tail, tail + 1.2, u);
  }
  // The cocoon: round the whole hull, a little past its nose and tail and a few of its radii off it,
  // densest against it, spreading as it thins out.
  float spread = 1.0 + 0.5 * dissolve;
  float dc = length(vec3(x / (2.2 * spread), y / (2.2 * spread), u * Lr / ((Lr + 1.4) * spread)));
  // Thinner than the spear: a ray crosses more of it.
  float round = ball > 0.0 ? 0.14 * smoothstep(1.2, 0.1, dc) : 0.0;
  // The residual: the gas the ship leaves behind, a sparse wake carrying on from the spear's end,
  // widening and thinning out over `march.w` half lengths.
  float residual = 0.0;
  float rEnd = tail + 1.2;
  if (wakeLen > 0.0 && u < rEnd && u > rEnd - wakeLen) {
    float s = (rEnd - u) / wakeLen;
    float rw = (mix(1.9, 3.0, size) + mix(0.8, 1.6, size) * s) * (1.0 + 0.5 * billow);
    residual = fieldRange.z * exp(-2.0 * (rhoW * rhoW) / (rw * rw)) * pow(1.0 - s, 1.5)
             * smoothstep(rEnd, rEnd - 0.8, u);
  }
  float shell = mix(max(spear, residual), round, ball);
  if (shell < 0.02) return vec2(-1.0, 0.0);

  // The flow: straight back (+z), bent along the hull near it, a little pushed off where it meets
  // the hull head on.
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
  float speed = (2.6 + 1.2 * near) * mix(1.3, 0.75, size) * (1.0 - 0.9 * dissolve);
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
  // The clumps are far larger than a cocoon: on one they would dim it all at once (a flicker), so
  // it keeps little of them.
  float wisps = smoothstep(0.3 + 0.4 * dissolve + 0.12 * behind, 0.72, nf + 0.2 * leave)
              * mix(smoothstep(0.32 + 0.1 * behind, 0.7, clumps), 1.0, 0.75 * ball);
  float d = 2.2 * shell * wisps * smoothstep(-0.02, 0.06, sd);
  // Hot where the gas meets the hull head on and parts round it (its nose, its leading edges).
  float front = near * smoothstep(0.3, 0.9, -into) * (1.0 - ball);
  d += front * 0.2 * wisps;
  float hot = (smoothstep(0.9, 1.6, d) + 0.25 * leave * wisps) * (1.0 - 0.7 * ball) + front * 0.15;
  return vec2(d * (1.0 - dissolve), hot);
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

// Where the eye's ray `V` enters and leaves the cylinder `cyl` (xyz its centre, w its half length)
// along `F`, `rad` wide, up to `dist` (enter >= leave: it misses).
vec2 cylinderSpan(vec4 cyl, vec3 F, float rad, vec3 V, float dist) {
  vec3 c0 = cyl.xyz;
  float halfLen = cyl.w;
  vec3 oc = -c0;
  float card = dot(F, V), caoc = dot(F, oc);
  float A = 1.0 - card * card;
  float Bq = dot(oc, V) - caoc * card;
  float Cq = dot(oc, oc) - caoc * caoc - rad * rad;
  float t0 = 0.0, t1 = dist;
  if (A > 1e-6) {
    float disc = Bq * Bq - A * Cq;
    if (disc <= 0.0) return vec2(1.0, 0.0);
    float h = sqrt(disc);
    t0 = max(t0, (-Bq - h) / A);
    t1 = min(t1, (-Bq + h) / A);
  } else if (Cq > 0.0) return vec2(1.0, 0.0);
  if (abs(card) > 1e-6) {
    float s0 = (-halfLen - caoc) / card, s1 = (halfLen - caoc) / card;
    t0 = max(t0, min(s0, s1));
    t1 = min(t1, max(s0, s1));
  } else if (abs(caoc) > halfLen) return vec2(1.0, 0.0);
  return vec2(t0, t1);
}

// Volume k's bounds along the eye's ray `V` (world units): a cylinder round its gas along the hull's
// axis, from the end of its wake to just ahead of its nose, as wide as the gas gets. Returns where
// the ray enters and leaves it (enter >= leave: it misses), up to `dist`; `cyl` gets the cylinder
// (xyz its centre, w its half length) and `rad` its radius, for the fade toward its bounds.
vec2 volumeSpan(int k, vec3 V, float dist, out vec4 cyl, out float rad) {
  vec3 o = hullPos[k].xyz;
  if (hullSpan[k].w < -0.5) {
    // A drive trail: its stretch round its point nearest the eye (`fieldLo.xy` along it).
    vec3 Ft = hullFwd[k].xyz;
    rad = volumeShape[k].z;
    cyl = vec4(o + Ft * (0.5 * (fieldLo[k].x + fieldLo[k].y)), 0.5 * (fieldLo[k].y - fieldLo[k].x));
    return cylinderSpan(cyl, Ft, rad, V, dist);
  }
  float scale = hullPos[k].w;
  vec3 F = hullFwd[k].xyz;
  vec3 U = hullUp[k].xyz;
  vec3 Rt = cross(F, U);
  float zc = hullSpan[k].x, Lm = hullSpan[k].y, Rm = hullSpan[k].z;
  float Lr = Lm / Rm;
  float stretch = min(volumeLook[k].y, 2.0);
  float spreadOut = 1.0 + 0.6 * volumeLook[k].z;
  float front = (style < 1.5 ? max(1.35, (Lr + 1.5) / Lr) : 1.4) * Lm * spreadOut;
  float rear = ((style < 1.5 ? 1.8 + max(march.w * 1.3 - 1.2, 0.0) : 3.2) + stretch) * Lm;
  rad = (style < 1.5 ? (march.w > 0.0 ? 6.0 : 4.6) : 5.5) * Rm * spreadOut * scale;
  vec3 middle = o + (Rt * fieldLo[k].w + U * fieldHi[k].w - F * zc) * scale;
  vec3 c0 = middle + F * (0.5 * (front - rear)) * scale;
  float halfLen = 0.5 * (front + rear) * scale;
  cyl = vec4(c0, halfLen);
  return cylinderSpan(cyl, F, rad, V, dist);
}


// Volume k's gas at `p` (eye-relative): its extinction (per world unit; -1 outside its shape, where
// a step may be longer) and the light it gives (`col`, times its strength).
// A drive trail's gas at `p` (eye-relative): the faint gas a ship left along the line it flew
// (TravelSheathSystem; DriveTraceSystem), soft round the line, widening as it ages, the structure of
// space there lit up in it (the noise anchored to the world by `space`, so a place always shows the
// same filaments), eroding into sparser wisps and fading out. Its extinction (-1 outside its tube),
// and its light (`col`).
float trailGas(int k, vec3 p, float rad, out vec3 col) {
  col = vec3(0.0);
  vec3 F = hullFwd[k].xyz;
  vec3 o = hullPos[k].xyz;
  float along = dot(p - o, F);
  vec3 radial = (p - o) - F * along;
  float rr = length(radial);
  if (rr > rad) return -1.0;
  // Where along the path (0 where the drive engaged .. 1 its newest end) and how old the gas is there.
  float L = fieldHi[k].x, fromA = fieldLo[k].z + along;
  float age = mix(volumeLook[k].y, volumeLook[k].z, clamp(fromA / L, 0.0, 1.0));
  if (age >= 1.0) return -1.0;
  float r0 = hullSpan[k].z;
  float expand = 1.0 + 2.5 * age;
  float w = r0 * volumeShape[k].x * expand;
  // The structure of space, sampled nearer the axis the more the gas has spread (it swells).
  vec3 qi = (p - radial * (1.0 - 1.0 / expand)) * space.w + space.xyz;
  vec4 wv = noise4(qi * 0.5);
  vec3 qw = qi + (wv.rgb - 0.5) * 1.2;
  float n = 0.6 * noise4(qw).r + 0.4 * noise4(qw * 2.7).g;
  // Its outline swells and narrows along it; toward its edges only its densest wisps are left.
  float x = rr / (w * (0.65 + 0.7 * wv.a));
  float profile = exp(-2.2 * x * x);
  if (profile < 0.01) return -1.0;
  float edge = min(x * x, 1.0);
  float wisps = smoothstep(0.38 + 0.15 * age + 0.2 * edge, 0.85, n);
  float ends = smoothstep(0.0, 6.0 * w, fromA) * smoothstep(0.0, 6.0 * w, L - fromA);
  float fade = (1.0 - age) * (1.0 - age);
  float h = clamp(wv.b * 1.3 - 0.15, 0.0, 0.999) * 5.0, hi = floor(h);
  vec3 hue = mix(travelColor((hi + 0.5) / 6.0), travelColor((min(hi + 1.0, 5.0) + 0.5) / 6.0), smoothstep(0.0, 1.0, h - hi));
  col = mix(vec3(0.22, 0.3, 1.0), hue * 0.8, 0.7) * 0.6 * volumeLook[k].x;
  return volumeShape[k].y * profile * wisps * ends * fade / r0;
}

float volumeGas(int k, vec3 p, vec4 cyl, float rad, out vec3 col) {
  col = vec3(0.0);
  if (hullSpan[k].w < -0.5) return trailGas(k, p, rad, col);
  vec3 o = hullPos[k].xyz;
  float scale = hullPos[k].w;
  vec3 F = hullFwd[k].xyz;
  float seed = hullFwd[k].w;
  vec3 U = hullUp[k].xyz;
  vec3 Rt = cross(F, U);
  float zc = hullSpan[k].x, Lm = hullSpan[k].y, Rm = hullSpan[k].z;
  float Lr = Lm / Rm;
  float stretch = min(volumeLook[k].y, 2.0);
  float dissolve = volumeLook[k].z;
  vec3 d = p - o;
  // Mesh space: x right, y up, z toward the tail.
  vec3 lp = vec3(dot(d, Rt), dot(d, U), -dot(d, F)) / scale;
  if (debug > 0.5) {
    float sdd = hullNormal(k, lp).w;
    col = sdd < 0.0 ? vec3(0.4, 0.0, 0.0) : sdd < 0.3 ? vec3(0.0, 0.08, 0.0) : vec3(0.0);
    return sdd < 0.3 ? 1.0 / (Rm * scale) : 0.0;
  }
  float u = (zc - lp.z) / Lm;
  float x = (lp.x - fieldLo[k].w) / Rm, y = (lp.y - fieldHi[k].w) / Rm;
  float rho = length(vec2(x, y));
  vec2 g = style < 1.5 ? cloud(k, lp, u, x, y, rho, stretch, dissolve, volumeLook[k].w, seed)
                       : cone(u, x, y, rho, stretch, dissolve, seed);
  if (g.x < 0.0) return -1.0;
  if (g.x <= 1e-4) return 0.0;
  // Thinned to the gas's density, and fading out quadratically toward the bounds marched (the outer
  // part of the cylinder's radius, the last stretch toward its ends), so it is never cut off where
  // they end.
  vec3 rel = p - cyl.xyz;
  float ax = dot(rel, F) / cyl.w;
  float rr = length(rel - F * (ax * cyl.w)) / rad;
  float eR = clamp((rr - 0.55) / 0.45, 0.0, 1.0), eA = clamp((abs(ax) - 0.7) / 0.3, 0.0, 1.0);
  g.x *= volumeShape[k].y * (1.0 - eR * eR) * (1.0 - eA * eA);
  float s = streaks(u, x, y, Lr, seed) * (1.0 - dissolve);
  vec3 base = style < 1.5 ? gasColor(lp, Rm, seed) : mix(vec3(0.45, 0.65, 1.1), gasColor(lp, Rm, seed), 0.4);
  col = (mix(base, vec3(1.0, 1.05, 1.2), clamp(g.y, 0.0, 1.0)) + vec3(1.2, 1.3, 1.5) * s * 1.5) * volumeLook[k].x;
  return 0.6 / (Rm * scale) * g.x;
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

  // The ships' gas shares one space: each volume's stretch of the ray is found first, then the ray
  // is marched once through them all, every step taking the gas of each volume it is in, so where
  // they overlap their gas mixes as one, whatever their order.
  vec2 span[12];
  vec4 cyl[12];
  float rad[12];
  float stepOf[12];
  // The volumes this ray crosses, in the order it enters them: each step looks only at those it
  // has entered, and stops at the first it has not.
  int hit[12];
  int hits = 0;
  float tStart = 1e30, tEnd = 0.0;
  int budget = 0;
  for (int k = 0; k < 12; k++) {
    span[k] = vec2(1.0, 0.0);
    stepOf[k] = 1e30;
    if (k >= volumeCount) continue;
    // Out-parameters go through locals: naga 30 cannot cache a pointer to a
    // dynamically indexed array element when it is passed to a call.
    vec4 cylK;
    float radK;
    span[k] = volumeSpan(k, V, dist, cylK, radK);
    cyl[k] = cylK;
    rad[k] = radK;
    if (span[k].y <= span[k].x) continue;
    // Steps of `march.x` hull radii, at most the ship's budget; longer through empty space.
    float most = hullUp[k].w;
    float n = clamp((span[k].y - span[k].x) / (march.x * hullSpan[k].z * hullPos[k].w), 4.0, most);
    stepOf[k] = (span[k].y - span[k].x) / n;
    tStart = min(tStart, span[k].x);
    tEnd = max(tEnd, span[k].y);
    budget += int(most);
    // In order of entry (an insertion: there are a few at most).
    int j = hits;
    while (j > 0 && span[hit[j - 1]].x > span[k].x) {
      hit[j] = hit[j - 1];
      j--;
    }
    hit[j] = k;
    hits++;
  }
  vec3 light = vec3(0.0);
  float T = 1.0;
  if (tStart < tEnd) {
    float t = tStart;
    bool first = true;
    for (int i = 0; i < 96; i++) {
      // Done once through, or once the gas hides what lies behind it.
      if (t >= tEnd || i >= budget || T < 0.03) break;
      float dt = 1e30, next = 1e30, ext = 0.0;
      vec3 glow = vec3(0.0);
      bool inside = false, empty = true;
      for (int j = 0; j < 12; j++) {
        if (j >= hits) break;
        int k = hit[j];
        if (t < span[k].x) {
          // Not entered yet, nor any after it.
          next = span[k].x;
          break;
        }
        if (t >= span[k].y) continue;
        inside = true;
        dt = min(dt, stepOf[k]);
        vec3 c;
        float e = volumeGas(k, V * t, cyl[k], rad[k], c);
        if (e < 0.0) continue;
        empty = false;
        ext += e;
        glow += e * c;
      }
      // Between the volumes: on to the next.
      if (!inside) {
        if (next >= 1e30) break;
        t = next;
        first = true;
        continue;
      }
      // The first step into a volume starts jittered, so its slices don't band.
      if (first) {
        first = false;
        t += jitter * dt;
        continue;
      }
      if (ext > 0.0) {
        float a = 1.0 - exp(-ext * dt);
        light += T * a * glow / ext;
        T *= 1.0 - 0.35 * a;
      }
      // Outside every volume's gas shape here the next step is longer; in a gap between wisps it
      // is not, so no wisp is stepped over.
      t += empty ? dt * march.y : dt;
    }
  }
  outColor = vec4(light, T);
}
