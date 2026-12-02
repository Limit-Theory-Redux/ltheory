#include fragment
#include math
#include space_fog
#include lattice_noise
#include travel_palette

/* -- The travel drive's glow round a ship under way ------------------------------
   Up to three ships (TravelSheathSystem; the pass has room for three hull fields), each wrapped in a volume of glowing
   gas, marched per pixel at half the resolution after everything is drawn;
   light/travel_apply puts it over the picture (a depth-aware upsample, so it
   stays sharp against the hulls). A ship's hull, drawn before, hides the glow
   behind it. Only the pixels whose ray crosses a cylinder round a ship's gas
   are marched, in as many steps as its length there needs. `style` picks the volume's shape:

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
    float pad0;
    vec4 hullPos[4];     // camera-relative origin of the hull's mesh, w the mesh's scale
    vec4 hullFwd[4];     // its forward, w a seed
    vec4 hullUp[4];      // its up
    vec4 hullSpan[4];    // x the hull's middle along z, y its half length, z its radius (mesh units), w 1 with a field
    vec4 fieldLo[4];     // the field's corner, mesh space; w the hull's middle along x
    vec4 fieldHi[4];     // its far corner; w the hull's middle along y
    vec4 volumeLook[4];  // x strength (0..1), y stretch (half lengths, the snap in), z dissolve (0..1), w ball (0..1)
    vec4 fieldRange;     // x the lowest distance a field holds (radii), y its span
};

#group 3
uniform sampler2D texDepth;
uniform sampler3D field0;
uniform sampler3D field1;
uniform sampler3D field2;

// Two octaves: the wisps' shape (the third adds little at the resolution they are marched at).
float fbm2(vec3 q, float seed) {
  return 0.62 * valueNoise3(ivec3(0), q + seed, 0x51a3u)
       + 0.38 * valueNoise3(ivec3(0), q * 2.3 + seed, 0x9e37u);
}

float fbm(vec3 q, float seed) {
  return 0.5 * valueNoise3(ivec3(0), q + seed, 0x51a3u)
       + 0.3 * valueNoise3(ivec3(0), q * 2.3 + seed, 0x9e37u)
       + 0.2 * valueNoise3(ivec3(0), q * 5.1 + seed, 0x2c1bu);
}

float fieldTap(int k, vec3 uvw) {
  if (k == 0) return textureLod(field0, uvw, 0.0).r;
  if (k == 1) return textureLod(field1, uvw, 0.0).r;
  return textureLod(field2, uvw, 0.0).r;
}

// The signed distance from mesh-space `lp` to hull k, in its radius: its field inside the field's
// box, a box's distance outside it (far from the hull either way).
float hullDistance(int k, vec3 lp) {
  vec3 lo = fieldLo[k].xyz, hi = fieldHi[k].xyz;
  vec3 uvw = (lp - lo) / (hi - lo);
  float R = hullSpan[k].z;
  float far = fieldRange.x + fieldRange.y;
  if (hullSpan[k].w < 0.5 || any(lessThan(uvw, vec3(0.0))) || any(greaterThan(uvw, vec3(1.0)))) {
    vec3 c = 0.5 * (lo + hi), h = 0.5 * (hi - lo);
    return length(max(abs(lp - c) - h, 0.0)) / R + far;
  }
  return fieldTap(k, uvw) * fieldRange.y + fieldRange.x;
}

// The hull's outward normal at `lp` (the field's gradient, four taps), and its distance there.
vec4 hullNormal(int k, vec3 lp, float R) {
  const vec2 e = vec2(1.0, -1.0);
  float h = 0.25 * R;
  float a = hullDistance(k, lp + e.xyy * h), b = hullDistance(k, lp + e.yyx * h);
  float c = hullDistance(k, lp + e.yxy * h), d = hullDistance(k, lp + e.xxx * h);
  vec3 g = e.xyy * a + e.yyx * b + e.yxy * c + e.xxx * d;
  float l = length(g);
  return vec4(l > 1e-6 ? g / l : vec3(0.0), 0.25 * (a + b + c + d));
}

// The cloud at mesh-space `lp`: density and how white-hot. `u` is along the hull (half lengths, +
// toward the nose), `x`, `y` across it and `rho` the distance from its axis (radii). Its shape is a
// pointed skin round the hull widening down the wake; its wisps are carried along the flow round
// the hull, which its distance field bends along the surface (and the gas never fills the hull).
vec2 cloud(int k, vec3 lp, float u, float x, float y, float rho, float stretch, float dissolve, float ball, float seed) {
  float R = hullSpan[k].z, Lr = hullSpan[k].y / R;
  float tip = 1.18;
  float tail = -1.8 - stretch;
  // The spear: a pointed skin, from a sharp tip just ahead of the nose widening slowly down the
  // hull's taper, as wide as the hull along it, billowing wider down the wake (radius in hull radii).
  float spear = 0.0;
  if (u <= tip && u >= tail) {
    float back = clamp((tip - u) / (tip - tail), 0.0, 1.0);
    float front = clamp((tip - u) / 1.1, 0.0, 1.0);
    float skin = 1.1 * pow(front, 0.75) * (1.0 - 0.25 * (1.0 - front)) + 1.6 * smoothstep(0.0, -1.8 - stretch, u);
    skin *= 1.0 + dissolve * 1.2;
    float width = (0.25 + 0.9 * back) * (1.0 + dissolve);
    float hug = (rho - skin) / width;
    spear = exp(-max(hug, -1.5 * (1.0 - back)) * max(hug, 0.0) - 0.15 * max(-hug, 0.0))
          * smoothstep(tail, tail + 1.2, u) * pow(1.0 - back, 0.8);
  }
  // The cocoon: round the whole hull, a little past its nose and tail and a few of its radii off it,
  // densest against it, spreading as it thins out.
  float spread = 1.0 + 0.5 * dissolve;
  float dc = length(vec3(x / (2.2 * spread), y / (2.2 * spread), u * Lr / ((Lr + 1.4) * spread)));
  // Thinner than the spear: a ray crosses more of it.
  float round = ball > 0.0 ? 0.26 * smoothstep(1.0, 0.25, dc) : 0.0;
  float shell = mix(spear, round, ball);
  if (shell < 0.02) return vec2(0.0);

  // The flow: straight back (+z), bent along the hull near it, a little pushed off where it meets
  // the hull head on; none of it inside the hull.
  vec4 nd = hullNormal(k, lp, R);
  vec3 n = nd.xyz;
  float sd = nd.w;
  if (sd < -0.02) return vec2(0.0);
  vec3 v = vec3(0.0, 0.0, 1.0);
  float near = exp(-max(sd, 0.0) / 0.5);
  float into = dot(v, n);
  if (into < 0.0) v = normalize(v - n * into * near + n * (-into) * 0.35 * near);
  // Swirls: where the flow leaves the hull (its downstream faces) and behind the stern.
  // A ball roils all through.
  float leave = near * smoothstep(0.0, 0.7, into) + smoothstep(-0.6, -1.3, u) * exp(-rho * 0.6) + 0.7 * ball;
  if (leave > 0.02) {
    vec3 cur = vec3(valueNoise3(ivec3(0), lp / R * 0.9 + seed + time * 0.4, 0x17a1u),
                    valueNoise3(ivec3(0), lp / R * 0.9 + seed + 7.0 + time * 0.4, 0x2b93u),
                    valueNoise3(ivec3(0), lp / R * 0.9 + seed + 13.0 + time * 0.4, 0x3f05u)) - 0.5;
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
  float clumps = valueNoise3(ivec3(0), vec3(x * 0.5, y * 0.5, -u * Lr * 0.08 + time * 1.2) + 31.0 + seed, 0x7b31u);
  float wisps = smoothstep(0.3 + 0.4 * dissolve, 0.72, nf + 0.2 * leave) * smoothstep(0.32, 0.7, clumps);
  float d = 2.2 * shell * wisps * smoothstep(-0.02, 0.06, sd);
  // The tip: a small hot point where the gas parts ahead of the nose (none on the ball).
  float cap = exp(-pow((u - tip + 0.08) / 0.08, 2.0)) * exp(-rho * 5.0) * (1.0 - ball);
  d += cap * 0.8;
  float hot = (smoothstep(0.8, 1.4, d) + 0.3 * leave * wisps) * (1.0 - 0.7 * ball) + cap * 0.4;
  return vec2(d * (1.0 - dissolve), hot);
}

vec2 cone(float u, float x, float y, float rho, float stretch, float dissolve, float seed) {
  float tip = 1.3;
  float s = tip - u;                  // half lengths behind the tip
  float reach = 3.2 + stretch;
  if (s < 0.0 || s > reach) return vec2(0.0);
  float shock = 1.15 * sqrt(2.2 * s) * (1.0 + dissolve * 0.8);
  float thick = 0.12 + 0.22 * s;
  float off = (rho - shock) / thick;
  float shell = exp(-off * off);
  // Streaked along its length: fine around, long along, streaming back.
  float a = atan(y, x);
  vec2 ring = vec2(cos(a), sin(a)) * 7.0;
  float n = valueNoise3(ivec3(0), vec3(ring, s * 0.8 + time * 4.0) + seed, 0x3c5du);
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
  float h = valueNoise3(ivec3(0), lp / R * vec3(0.45, 0.45, 0.18) + vec3(0.0, 0.0, -time * 0.9) + seed * 5.0, 0x6d2bu);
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
  float n = valueNoise3(ivec3(0), vec3(ring, u * Lr * 0.25 + time * 9.0) + seed * 3.0, 0x4e2fu);
  return smoothstep(0.86, 0.97, n);
}

void main() {
  vec3 V = normalize(worldDir);
  float depth = texelFetch(texDepth, fogDepthPixel(uv, textureSize(texDepth, 0)), 0).x;
  float dist = (depth <= 0.0 || depth >= 0.5 * farPlane) ? 1e30 : depth;
  float jitter = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));

  vec3 light = vec3(0.0);
  float T = 1.0;
  for (int k = 0; k < 3; k++) {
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
    float stretch = min(volumeLook[k].y, 2.0);
    float dissolve = volumeLook[k].z;
    // A cylinder round the gas along the hull's axis (world units): from the end of its wake to just
    // ahead of its nose, as wide as the gas gets; the ray is marched only where it crosses it.
    float spreadOut = 1.0 + 0.6 * dissolve;
    float front = (style < 1.5 ? max(1.35, (Lr + 1.5) / Lr) : 1.4) * Lm;
    float rear = ((style < 1.5 ? 1.8 : 3.2) + stretch) * Lm;
    float radius = (style < 1.5 ? 4.2 : 5.5) * Rm * spreadOut * scale;
    vec3 middle = o + (Rt * fieldLo[k].w + U * fieldHi[k].w - F * zc) * scale;
    vec3 c0 = middle + F * (0.5 * (front - rear)) * scale;
    float halfLen = 0.5 * (front + rear) * scale;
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
    // Steps by how much of the gas the ray crosses: about half the hull's radius each.
    int steps = int(clamp((t1 - t0) / (0.45 * Rm * scale), 8.0, 28.0));
    float dt = (t1 - t0) / float(steps);
    float sigma = 0.6 / (Rm * scale);
    for (int i = 0; i < 28; i++) {
      // Done once the gas hides what lies behind it.
      if (i >= steps || T < 0.03) break;
      float t = t0 + (float(i) + jitter) * dt;
      vec3 d = V * t - o;
      // Mesh space: x right, y up, z toward the tail.
      vec3 lp = vec3(dot(d, Rt), dot(d, U), -dot(d, F)) / scale;
      float u = (zc - lp.z) / Lm;
      float x = (lp.x - fieldLo[k].w) / Rm, y = (lp.y - fieldHi[k].w) / Rm;
      float rho = length(vec2(x, y));
      vec2 g = style < 1.5 ? cloud(k, lp, u, x, y, rho, stretch, dissolve, volumeLook[k].w, seed)
                           : cone(u, x, y, rho, stretch, dissolve, seed);
      if (g.x <= 1e-4) continue;
      float s = streaks(u, x, y, Lr, seed) * (1.0 - dissolve);
      vec3 base = style < 1.5 ? gasColor(lp, Rm, seed) : mix(vec3(0.45, 0.65, 1.1), gasColor(lp, Rm, seed), 0.4);
      vec3 col = mix(base, vec3(1.0, 1.05, 1.2), clamp(g.y, 0.0, 1.0)) + vec3(1.2, 1.3, 1.5) * s * 1.5;
      float a = 1.0 - exp(-sigma * g.x * dt);
      light += T * a * col * strength;
      T *= 1.0 - 0.35 * a;
    }
  }
  outColor = vec4(light, T);
}
