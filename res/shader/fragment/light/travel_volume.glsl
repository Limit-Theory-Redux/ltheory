#include fragment
#include math
#include space_fog
#include drive_gas
#include air_burn

/* -- The travel drive's gas round a ship under way --------------------------------
   Up to eight ships (TravelSheathSystem), each wrapped in the thin gas its drive sweeps
   up (include/drive_gas), marched per pixel at a share of the resolution after everything
   is drawn; light/drive_gas_apply puts it over the picture (a depth-aware upsample, so it
   stays sharp against the hulls). A ship's hull, drawn before, hides the gas behind it.

   The gas hangs in a few broad veils of smoke round the hull, one outside the other, billowing,
   drawn out along its flow and torn, dark gaps between their sheets. Each has a clean outer edge and is soft
   within: the outermost is the front the gas piles up at, close ahead of the nose and hot
   there, opening down the hull. The hull's distance
   field (Shared/Helpers/HullField) gives the layers its own shape: a place's `height` is how
   far off the hull it lies, of the way to the front. A shield that is up keeps
   to the hull like a skin, and glows where the gas meets it. Behind the stern the layers close into a tube
   that draws in slowly to the trail the ship leaves (effect/drive_path). Between them hangs a faint
   haze.

   While the drive charges the veils lie loose round the whole hull and are drawn in as it
   fills (`ball`). Once the drive lets go of them (`dissolve`) they fly off outward, tear and cool: at the
   drop out they run on ahead of the ship (`drift`), the wake overtaking it; at the jump out the ship
   bursts through its cocoon, which stays behind as a volume of its own.

   A veil's edge is far sharper than a step of the march. How much of its light lies between
   two steps is worked out from the heights at both (`veilIntegral`), and its smoke is read
   at the middle of that light (`veilMiddle`): a step can't miss it. All a step reads is taken there, so
   nothing jumps where a veil passes from one step to the next, and the steps leave no lines or grain in the
   gas. The cost is kept
   down further: only the pixels whose ray crosses a cylinder round a ship's gas are
   marched, in steps of `march.x` hull radii (at most the ship's own budget, fewer for a
   ship small on screen), longer outside the front (`march.y`); the hull fields are one
   texture (Shared/Helpers/HullFieldAtlas) whose one read gives the distance and the normal;
   the noise is a texture too (`noiseTex`, 64^3 lattice values, four fields in its
   channels), smooth value noise in one filtered read. With `march.z` at 0 or 1 only that
   half of the pixels (a checkerboard) is marched this frame; the others keep last frame's
   (`prevVolume`).

   A ship that flies fast through a planet's air burns (AirBurnSystem, include/air_burn). Without the drive the
   air strikes the hull itself: a thin glowing layer lies before what faces the way it moves (`airWay`, not the
   way it points), and closes behind it into a wake; what it strikes heats up and glows on after it (`airLook.z`).
   Such a ship has no gas of its own, and its volume lies along its way. Under the drive the front of the gas
   catches the air before it reaches the hull, and burns along its outside.

   The ship the eye is in is not one of them: its pilot sits above the hull, over most of its gas.
   `ownGas` draws the same smoke as it looks from inside: a few open bowls round the way ahead, the
   gas parting before the nose and streaming past round the rim of the view, the rest of it clear. A ray crosses
   each bowl once, at a place worked out exactly, so it takes no march.

   Everything is worked in the hull's mesh space (x right, y up, z toward the tail), in its
   radius.

   out.rgb: the gas's light; out.a: how much of what lies behind it shows.
----------------------------------------------------------------------------- */

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    float time;          // seconds (wrapped)
    int volumeCount;
    vec4 march;          // x a step (hull radii), y a step through empty space (steps), z the checkerboard half marched this frame (-1: all), w the wake's length (half lengths)
    vec4 atlasSize;      // xyz the hull field atlas's size (cells)
    vec4 fieldRange;     // x the lowest distance a field holds (radii), y its span, zw how long gas let go of takes to be gone: at a drop out and at a jump out (seconds)
    vec4 hullPos[8];     // camera-relative origin of the hull's mesh, w the mesh's scale
    vec4 hullFwd[8];     // its forward, w a seed
    vec4 hullUp[8];      // its up, w the most steps its gas takes
    vec4 hullSpan[8];    // x the hull's middle along z, y its half length, z its radius (mesh units), w its field's cells along z
    vec4 fieldLo[8];     // the field's corner, mesh space; w the hull's middle along x
    vec4 fieldHi[8];     // its far corner; w the hull's middle along y
    vec4 fieldSlot[8];   // xy where its slot starts in the atlas (cells), zw its cells along x and y
    vec4 volumeLook[8];  // x strength (0..1), y how far the gas has run on ahead of the hull (half lengths), z dissolve (0..1), w ball (0..1)
    vec4 volumeShape[8]; // x the ship's size (0 a fighter's .. 1 a capital ship's), y the gas's density, z what it is made of (`driveGas`), w how much of its shield is up (0..1)
    vec4 volumeShake[8]; // x how hard hits shake the drive's field (0..1): arcs run over the gas
    vec4 airWay[8];      // xyz the way the ship moves through the air (unit), w how hot the air is it strikes (K; 0: none)
    vec4 airLook[8];     // x how far that stands off the hull (radii), y how far its wake reaches (radii), z how hot the hull itself is (K)
    vec4 ownAir;         // `airWay` of the ship the eye is in
    vec4 ownFwd;         // the ship the eye is in: its forward, w a seed
    vec4 ownUp;          // its up, w its radius (world units; 0: the eye is in none)
    vec4 ownLook;        // x strength, y how much of its shield is up, z dissolve, w ball (as `volumeLook`)
    vec4 ownShape;       // x its size, y its gas's density, z what it is made of (as `volumeShape`), w how hard hits shake its drive's field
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

// Hull k's outward normal at mesh-space `lp` (xyz) and its signed distance there (w, radii): one
// read of its field in the atlas. Outside the field's box the distance goes on from the box's nearest
// point (what the field reads there, and how far out from it), turning the normal outward, up to the
// farthest a field holds: the gas's shape runs on smoothly past the box rather than being cut flat at
// its faces.
vec4 hullNormal(int k, vec3 lp) {
  vec3 lo = fieldLo[k].xyz, hi = fieldHi[k].xyz;
  float far = fieldRange.x + fieldRange.y;
  vec3 cells = vec3(fieldSlot[k].zw, hullSpan[k].w);
  vec3 c = (lp - lo) / (hi - lo) * cells;
  vec3 cc = clamp(c, vec3(0.5), cells - 0.5);
  // How far out of the box, in hull radii, and which way
  vec3 off = (c - cc) / cells * (hi - lo) / max(hullSpan[k].z, 1e-6);
  float out_ = length(off);
  if (out_ >= far) return vec4(0.0, 0.0, 0.0, far);
  vec3 at = vec3(fieldSlot[k].xy, 0.0) + cc;
  vec4 t = textureLod(fieldAtlas, at / atlasSize.xyz, 0.0);
  vec3 n = t.xyz * 2.0 - 1.0;
  float l = length(n);
  n = l > 1e-4 ? n / l : vec3(0.0);
  float d = t.w * fieldRange.y + fieldRange.x;
  if (out_ > 0.0) {
    n = normalize(n + off / out_ * min(out_ * 4.0, 1.0) + vec3(1e-6));
    d = min(d + out_, far);
  }
  return vec4(n, d);
}

// Where a place lies in a ship's gas.
struct Place {
  float height;  // off the hull, of the way to the front: 0 on it, 1 at the front
  float slope;   // how fast that changes along the ray (a radius)
  float lift;    // off the hull (radii)
  float down;    // 0 the nose .. 1 the stern's wake
  float fold;    // -0.5 .. 0.5, how the inner veils sway in and out
  float wake;    // 0 round the hull and close behind it .. 1 where the wake is round
  float facing;  // how squarely the hull there meets the gas (0..1)
  vec2 across;   // from the gas's axis (radii)
  float along;   // from the hull's middle toward the nose (radii)
};

// How far off its axis the gas in the wake reaches: as wide as it left the hull, drawing in slowly.
float wakeWidth(float u, float size) {
  return mix(1.05, 1.25, size) * (1.0 - 0.3 * smoothstep(-1.5, -1.0 - march.w, u));
}

// How long volume k's gas has been streaming back past the hull (seconds): no further once it is let go.
float streamed(int k) {
  return time - volumeLook[k].z * mix(fieldRange.z, fieldRange.w, volumeLook[k].w);
}

// The place at mesh-space `lp`, on a ray that runs `dir` (unit, mesh space).
Place placeOf(int k, vec3 lp, vec3 dir) {
  Place g;
  float R = hullSpan[k].z, Lr = hullSpan[k].y / R;
  float size = volumeShape[k].x, seed = hullFwd[k].w;
  float ball = volumeLook[k].w;
  // Once let go it widens fast, then ever more slowly.
  float loose = volumeLook[k].z * (2.0 - volumeLook[k].z);
  // It runs on ahead whole; a cocoon left behind is only drawn out after the ship that burst through it.
  float drift = volumeLook[k].y;
  lp.z += drift * hullSpan[k].y * mix(1.0, smoothstep(-1.0, 1.0 + drift, (hullSpan[k].x - lp.z) / hullSpan[k].y), ball);
  float u = (hullSpan[k].x - lp.z) / hullSpan[k].y;
  g.along = u * Lr;
  g.across = vec2(lp.x - fieldLo[k].w, lp.y - fieldHi[k].w) / R;
  // Behind the stern the gas keeps the shape the hull gave it: the distance there is from the hull's outline.
  float stern = hullSpan[k].x + 0.85 * hullSpan[k].y;
  bool past = lp.z > stern && ball < 1.0;
  vec4 nd = hullNormal(k, vec3(lp.xy, past ? mix(stern, lp.z, ball) : lp.z));
  g.lift = max(nd.w, 0.0);
  g.facing = past ? 0.0 : clamp(-nd.z, 0.0, 1.0);
  g.down = clamp((1.05 - u) / 2.5, 0.0, 1.0);
  g.wake = smoothstep(-0.9, -4.5, u) * (1.0 - ball);
  // The front opens like a bow wave, quickly at the nose and ever less behind it, and stays open past the
  // stern. It billows, gently at the nose and more down the hull; the wake's axis wanders a little.
  vec4 roll = noise4(vec3(g.across * 0.35, g.along * 0.16 + streamed(k) * 1.1) + seed * 2.0) - 0.5;
  float front = mix(0.07, 0.10, size) + mix(0.55, 0.70, size) * sqrt(g.down);
  // Loose round the whole hull while the drive charges, drawn in as it fills.
  front = mix(front, 0.95 - 0.45 * volumeLook[k].x, ball) * (1.0 + (0.4 * (0.2 + g.down) + 1.1 * loose) * roll.x);
  // Let go: it flies off, on ahead most of all.
  front *= 1.0 + loose * (1.3 + mix(1.6, 0.6, ball) * smoothstep(-0.2, 1.0, u));
  vec2 off = g.across - roll.yz * 0.6 * g.wake;
  float width = wakeWidth(u, size) * (1.0 + 0.6 * loose) * (1.0 + 0.4 * roll.x);
  g.fold = roll.w;
  g.height = mix(g.lift / front, length(off) / width, g.wake);
  g.slope = mix(nd.w > 0.0 ? dot(nd.xyz, past ? vec3(dir.xy, dir.z * ball) : dir) / front : 0.0, dot(off, dir.xy) / max(length(off), 1e-3) / width, g.wake);
  return g;
}

// How dense the gas is at a place: smoke, in broad sheets drawn out along the flow with little or nothing
// between them, billowing and curling within them. `row` is the veil, `stream` how long it has streamed
// back (seconds). `hue`: 0..1, slowly changing from place to place.
float smoke(Place g, float row, float seed, float torn, float stream, out float hue) {
  // The sheets run round the axis from the nose to the wake, and stream back.
  vec2 round_ = g.across / max(length(g.across), 0.35);
  float flow = g.along * 0.055 + stream * (0.42 + 0.1 * row);
  vec4 broad = noise4(vec3(round_ * 1.15, flow * 1.5 + row * 7.0) + seed);
  // The billows lie where they are, about three times as long as wide, each size curled by the one above it.
  vec3 q = vec3(g.across * 0.9, g.along * 0.27 + stream * (2.0 + 0.45 * row)) + seed * 3.0 + row * 11.0;
  vec4 n = noise4(q + (broad.xyw - 0.5) * 1.3);
  vec4 m = noise4(q * 2.2 + (n.yzw - 0.5) * 1.5);
  vec4 l = noise4(q * 4.9 + (m.yzw - 0.5) * 1.3);
  hue = clamp(broad.w * 0.7 + n.w * 0.3, 0.0, 1.0);
  float billow = 0.50 * n.x + 0.33 * m.x + 0.17 * l.x;
  float sheet = smoothstep(0.30 + 0.2 * torn, 0.70 + 0.15 * torn, broad.z * 0.55 + billow * 0.45);
  float puffs = smoothstep(0.26 + 0.15 * torn, 0.80, billow);
  return (0.04 + sheet) * (0.12 + 1.25 * puffs);
}

// The arcs hits send over a drive's gas at `p` (radii): thin threads, somewhere else 14 times a second (0..1).
float arcs(vec3 p, float seed) {
  float jump = floor(time * 14.0);
  vec4 n = noise4(p * vec3(1.7, 1.7, 0.9) + seed * 5.0 + jump * vec3(3.7, 5.3, 7.9));
  // Jagged: the threads kink on a finer noise. A thin bright core in a faint glow.
  float off = abs(n.x - 0.5 + 0.16 * (noise4(p * 6.0 + jump * 2.3).x - 0.5));
  float thread = exp(-off * off / 0.0005) + 0.1 * exp(-off * off / 0.004);
  // Only some of them at a time.
  return thread * smoothstep(0.5, 0.62, n.y);
}

// Volume k's gas between two steps of the march, `q` (its place `f`) and `p` (its place `g`), eye-relative: how
// much of it there is on average (0 none) and its light (`col`).
float hullGas(int k, vec3 q, Place f, vec3 p, Place g, vec4 cyl, float rad, out vec3 col) {
  col = vec3(0.0);
  float dissolve = volumeLook[k].z, ball = volumeLook[k].w, seed = hullFwd[k].w;
  float loose = dissolve * (2.0 - dissolve);
  // Halfway the height follows its slopes at both ends (a ray that only grazes a veil dips into it and out).
  float way = length(p - q) / (hullPos[k].w * hullSpan[k].z);
  float dip = clamp(0.125 * way * (f.slope - g.slope), -0.6, 0.6);
  float between = max(0.5 * (f.height + g.height) + dip, 0.0);
  float down = 0.5 * (f.down + g.down);
  // The veils, the front first, sharp on their outer side until the gas is let go; `at`: where between the two steps the middle of their light lies, `row`: which
  // veil it is of, on average.
  float all = 0.0, at = 0.0, row = 0.0;
  for (int i = 0; i < 3; i++) {
    float fi = float(i);
    float from = f.height - (1.0 - 0.36 * fi + 0.35 * fi * f.fold), to = g.height - (1.0 - 0.36 * fi + 0.35 * fi * g.fold);
    float mid = between - (1.0 - 0.36 * fi + 0.175 * fi * (f.fold + g.fold));
    float inner = 0.34 - 0.07 * fi, outer = 0.05 + 0.05 * fi + 0.06 * down + 0.4 * loose;
    float a = 0.5 * (1.0 - 0.25 * fi) * veilIntegral(from, mid, inner, outer);
    float b = 0.5 * (1.0 - 0.25 * fi) * veilIntegral(mid, to, inner, outer);
    all += a + b;
    at += a * 0.5 * veilMiddle(from, mid, inner, outer) + b * (0.5 + 0.5 * veilMiddle(mid, to, inner, outer));
    row += (a + b) * fi;
  }
  float haze = 0.5 * (veilIntegral(f.height, between, 0.79, 0.79) + veilIntegral(between, g.height, 0.79, 0.79))
             * (1.0 - exp(-0.5 * (f.lift + g.lift) / 0.1));
  if (all < 0.004 && haze < 0.01) return 0.0;
  at = (at + 0.2 * haze) / max(all + 0.4 * haze, 1e-5);
  row /= max(all, 1e-3);
  // The gas there.
  Place c;
  c.height = mix(f.height, g.height, at);
  c.down = mix(f.down, g.down, at);
  c.facing = mix(f.facing, g.facing, at);
  c.wake = mix(f.wake, g.wake, at);
  c.across = mix(f.across, g.across, at);
  c.along = mix(f.along, g.along, at);
  // Fading toward the ends of the bounds marched, so it is never cut off there.
  vec3 rel = mix(q, p, at) - cyl.xyz;
  vec3 F = hullFwd[k].xyz;
  float ax = dot(rel, F);
  float side = length(rel - F * ax) / rad;
  float ends = (1.0 - smoothstep(0.8, 1.0, side)) * smoothstep(0.0, 1.0 * cyl.w, ax + cyl.w)
             * smoothstep(0.0, 0.08 * cyl.w, cyl.w - ax);
  // Struck hardest where the hull meets it squarely: the nose and the leading edges.
  float struck = max(exp(-c.down * 7.0), 0.7 * c.facing * exp(-1.5 * c.height)) * (1.0 - ball) * (1.0 - dissolve);
  // A shield lies on the hull like a skin under the drive: the gas glows along the whole of it.
  float skin = volumeShape[k].w * 0.5 * (veilIntegral(f.height, between, 0.14, 0.14) + veilIntegral(between, g.height, 0.14, 0.14))
             * (1.0 - c.wake) * (1.0 - ball) * (1.0 - dissolve);
  float hue;
  float dense = smoke(c, 0.0, seed, 0.6 * dissolve, streamed(k), hue);
  // Its billows stand out: bright where it is thick, near nothing in the gaps.
  dense *= 0.3 + 1.3 * smoothstep(0.12, 0.8, dense);
  float amount = all * mix(dense, 0.6, 0.45 * struck) * 0.55 * (1.0 + 1.5 * struck) + haze * dense * 0.24
               + skin * (0.25 + 0.9 * dense);
  float heat = mix(0.56 + 0.28 * exp(-c.down * 3.5), 0.95, max(struck, 0.8 * skin)) * (1.0 - 0.62 * dissolve) - 0.05 * row;
  col = driveGas(clamp(heat, 0.0, 1.0), driveKind(volumeShape[k].z, hue)) * volumeLook[k].x;
  if (volumeShake[k].x > 0.0) {
    // Sparks on the skin near its front, white-blue: found where the ray crosses it, or they would break up into dots.
    float skinF = f.height - 0.75, skinG = g.height - 0.75;
    float spark = 0.0;
    if (skinF * skinG < 0.0) {
      float t = skinF / (skinF - skinG);
      spark = volumeShake[k].x * arcs(vec3(mix(f.across, g.across, t), mix(f.along, g.along, t)), seed)
            * (1.0 - mix(f.wake, g.wake, t)) * (1.0 - dissolve) * 0.4 / max(way, 0.02);
    }
    col = (col * amount + vec3(5.0, 7.5, 11.0) * spark) / max(amount + spark, 1e-5);
    amount += spark;
  }
  if (airWay[k].w > 0.0) {
    // The air burns where the front meets it squarely, deep into it and soft on its outside, and tears off along the sides in tongues.
    float outside = 0.35 * (veilIntegral(f.height - 0.9, between - 0.9, 0.7, 0.6) + veilIntegral(between - 0.9, g.height - 0.9, 0.7, 0.6));
    float square = max(0.5 * exp(-4.0 * c.down), 0.75 * c.facing * c.facing * exp(-1.5 * c.down));
    float tongues = smoothstep(0.12, 0.7, dense);
    float burn = outside * airShown(airWay[k].w) * (square * (0.35 + 1.1 * tongues) + 0.45 * tongues * tongues * exp(-2.4 * c.down))
               * (1.0 - c.wake) * (1.0 - ball) * (1.0 - dissolve);
    float cooled = airWay[k].w * (1.0 - 0.6 * smoothstep(0.0, 0.8, c.down));
    col = (col * amount + mix(airWake(cooled), airGlow(cooled), square) * burn) / max(amount + burn, 1e-5);
    amount += burn;
  }
  return amount * ends * (1.0 - dissolve) * volumeShape[k].y * 0.6 / (hullSpan[k].z * hullPos[k].w);
}

// Volume k's way through the air in its mesh space.
vec3 airWayOf(int k) {
  vec3 F = hullFwd[k].xyz, U = hullUp[k].xyz, w = airWay[k].xyz;
  return vec3(dot(w, cross(F, U)), dot(w, U), -dot(w, F));
}

// Half the length of volume k's hull along its way (radii), about.
float airHalf(vec3 way, int k) {
  return mix(1.0, hullSpan[k].y / hullSpan[k].z, abs(way.z));
}

// Where a place lies in the air a hull strikes.
struct Air {
  float lift;    // off the hull (radii)
  float facing;  // how squarely the hull there meets the air (1), or lies in its lee (-1)
  float back;    // how far back along the way from the hull's middle (radii)
  vec2 across;   // from the line it flies along (radii)
};

Air airAt(int k, vec3 lp, vec3 way) {
  Air a;
  vec4 nd = hullNormal(k, lp);
  a.lift = max(nd.w, 0.0);
  a.facing = dot(nd.xyz, way);
  vec3 rel = (lp - vec3(fieldLo[k].w, fieldHi[k].w, hullSpan[k].x)) / hullSpan[k].z;
  a.back = -dot(rel, way);
  vec3 side = normalize(cross(way, abs(way.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  a.across = vec2(dot(rel, side), dot(rel, cross(way, side)));
  return a;
}

// The air volume k's hull strikes between two steps of the march (`f`, `g`): how much of it glows on average,
// and its light (`col`).
float struckAir(int k, Air f, Air g, vec3 way, out vec3 col) {
  float kelvin = airWay[k].w, reach = airLook[k].y, half_ = airHalf(way, k);
  float facing = 0.5 * (f.facing + g.facing), back = 0.5 * (f.back + g.back);
  vec2 across = 0.5 * (f.across + g.across);
  // The layer before the hull: brightest on what meets the air squarely and before the nose, a thin rest along the
  // flanks, thickest where the air slides off sideways.
  float square = smoothstep(0.1, 0.95, facing);
  float down = clamp(0.5 * (back + half_) / half_, 0.0, 1.0);
  float thick = airLook[k].x * (1.0 + 1.6 * (1.0 - clamp(facing, 0.0, 1.0)));
  float layer = veilIntegral(f.lift / thick - 0.3, g.lift / thick - 0.3, 0.35, 0.65)
              * smoothstep(-0.3, 0.3, facing) * mix(0.28, 1.0, square * square) * exp(-1.5 * down);
  // Behind it the air closes in to a neck, then spreads slowly.
  float past = back - half_;
  float width = mix(0.9, 0.58, smoothstep(-0.6 * half_, 1.6, past)) + 0.05 * max(past - 1.6, 0.0);
  float r = length(across) / width;
  float wake = exp(-r * r) * smoothstep(-1.1 * half_, 0.3, past) * exp(-max(past, 0.0) / reach)
             * (1.0 - smoothstep(1.7, 2.2, past / reach));
  // Flames: streaked along the way, streaming back.
  Place c;
  c.across = across * 1.5;
  c.along = -back * 0.8;
  float hue;
  float dense = smoke(c, 1.0, hullFwd[k].w, 0.5, time * 2.2, hue);
  float torn = smoothstep(0.1, 0.75, dense);
  layer *= mix(0.75 + 0.35 * torn, 1.5 * torn, clamp(0.2 + 1.2 * down, 0.0, 1.0)) * 0.6 / airLook[k].x;
  wake *= dense * 2.2;
  float cool = exp(-max(past + 0.5 * half_, 0.0) / (1.4 * reach));
  vec3 hot = airGlow(kelvin * mix(0.62, 1.0, square) * (1.0 - 0.25 * down));
  vec3 tail = airWake(kelvin * mix(0.5, 0.9, cool) * (0.85 + 0.3 * hue));
  col = (hot * layer + tail * wake) / max(layer + wake, 1e-5);
  float edge = 1.0 - smoothstep(1.7, 2.3, length(across));
  return (layer + wake) * edge * airShown(kelvin) / (hullSpan[k].z * hullPos[k].w);
}

// The glow of volume k's hull itself at mesh-space `lp` on it, by how squarely it met the air there.
vec3 hotHull(int k, vec3 lp) {
  vec4 nd = hullNormal(k, lp);
  float facing = clamp(dot(nd.xyz, airWayOf(k)), 0.0, 1.0);
  // Metal is seen by its own light alone: a brighter orange than gas as hot, which shines through itself
  return 1.3 * thermalGlow(1.3 * airLook[k].z * mix(0.5, 1.0, sqrt(facing))) * (1.0 - smoothstep(0.05, 0.12, abs(nd.w)));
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
  float scale = hullPos[k].w;
  vec3 F = hullFwd[k].xyz;
  vec3 U = hullUp[k].xyz;
  vec3 Rt = cross(F, U);
  float zc = hullSpan[k].x, Lm = hullSpan[k].y, Rm = hullSpan[k].z;
  float Lr = Lm / Rm;
  vec3 middle = o + (Rt * fieldLo[k].w + U * fieldHi[k].w - F * zc) * scale;
  if (volumeLook[k].x <= 0.0) {
    // Only air: along the way it moves, from just ahead of it to the end of its wake.
    float half_ = airHalf(airWayOf(k), k);
    float before = half_ + 1.0, behind = half_ + 2.2 * airLook[k].y;
    rad = 2.3 * Rm * scale;
    cyl = vec4(middle + airWay[k].xyz * (0.5 * (before - behind)) * Rm * scale, 0.5 * (before + behind) * Rm * scale);
    return cylinderSpan(cyl, airWay[k].xyz, rad, V, dist);
  }
  float drift = volumeLook[k].y;
  float spreadOut = 1.0 + 0.6 * volumeLook[k].z;
  float front = max(1.35, (Lr + 1.5) / Lr) * Lm * spreadOut + drift * Lm;
  float rear = (1.2 + march.w - drift) * Lm;
  rad = 2.6 * Rm * spreadOut * scale;
  vec3 c0 = middle + F * (0.5 * (front - rear)) * scale;
  float halfLen = 0.5 * (front + rear) * scale;
  cyl = vec4(c0, halfLen);
  return cylinderSpan(cyl, F, rad, V, dist);
}

// How many bowls of gas the eye's own ship shows, one outside the other.
#define BOWLS 5

// The gas of the ship the eye is in, along the eye's ray `V` up to `dist`: its light, and in `through` how
// much of what lies behind it shows.
vec3 ownGas(vec3 V, float dist, out float through) {
  through = 1.0;
  vec3 light = vec3(0.0);
  vec3 F = ownFwd.xyz, U = ownUp.xyz;
  float strength = ownLook.x, shield = ownLook.y, dissolve = ownLook.z, ball = ownLook.w, seed = ownFwd.w;
  float ahead = dot(V, F);
  vec2 aside = vec2(dot(V, cross(F, U)), dot(V, U));
  float out_ = length(aside);
  // Only the rim of the view shows it: the player steers and aims over the rest, with thin marks that
  // bright smoke would drown. Fainter still while the drive charges, when a fight may be going on.
  float clear = smoothstep(0.28, 0.85, out_);
  clear = mix(0.015, 1.0, clear * clear) * smoothstep(-0.95, -0.4, ahead) * (1.0 - 0.5 * ball);
  vec4 sway = noise4(vec3(aside * 1.3, time * 0.35) + seed * 2.0) - 0.5;
  // Loose and wide while the drive charges, drawn in as it fills; flying off once it lets go.
  float wide = mix(1.0, 1.7 - 0.7 * strength, ball) * (1.0 + 1.8 * dissolve) * mix(1.0, 1.3, ownShape.x);
  for (int i = 0; i < BOWLS; i++) {
    float fi = float(i);
    float spread = (0.75 + 0.34 * fi) * wide * (1.0 + 0.45 * (i % 2 == 0 ? sway.x : sway.y));
    // The bowl is where r * r = open * (tip - x), x ahead of the eye and r off its axis (radii).
    float tip = 2.6 * spread, open = 1.15 * spread;
    float t = 2.0 * open * tip
            / max(open * ahead + sqrt(open * open * ahead * ahead + 4.0 * out_ * out_ * open * tip), 0.05);
    Place g;
    g.across = aside * t;
    // Slower than it streams past the hull seen from outside: so close it would flicker by.
    g.along = ahead * t - time * 4.0;
    float hue;
    float dense = smoke(g, fi * 0.7, seed, 0.2 + 0.5 * dissolve, time, hue);
    // Its billows stand out against dark gaps: the eye is in their midst, with no hull behind them.
    dense *= 0.25 + 1.1 * smoothstep(0.15, 0.9, dense);
    // The way through it, longer where the ray only grazes it; fading far behind and past what the ray hits.
    float r = out_ * t;
    float square = abs(2.0 * r * out_ + open * ahead) / sqrt(4.0 * r * r + open * open);
    float amount = dense * clear / max(square, 0.4) * exp(-0.12 * t) * (1.0 - 0.09 * fi)
                 * step(t * ownUp.w, dist) * (1.0 - dissolve) * ownShape.y;
    float a = 1.0 - exp(-amount * 0.55);
    // Hottest where it has just been struck, ahead; more so with a shield up.
    float struck = exp(-0.9 * max(tip - ahead * t, 0.0) / spread) * (1.0 - ball) + (i == 0 ? 0.2 * shield : 0.0);
    float heat = (0.58 + 0.24 * struck) * (1.0 - 0.62 * dissolve) - 0.03 * fi;
    light += through * a * strength * driveGas(clamp(heat, 0.0, 1.0), driveKind(ownShape.z, hue));
    if (ownShape.w > 0.0 && i < 2)
      light += through * ownShape.w * arcs(vec3(g.across, ahead * t), seed + fi) * clear * step(t * ownUp.w, dist) * (1.0 - dissolve)
             * strength * vec3(0.9, 1.35, 2.0);
    through *= 1.0 - 0.35 * a * strength;
  }
  return light;
}

// The burning air round the ship the eye is in: thin tongues of it streaming out over the rim of the view, the way
// ahead clear.
vec3 ownBurn(vec3 V) {
  vec3 way = ownAir.xyz;
  float ahead = dot(V, way);
  vec3 side = normalize(cross(way, abs(way.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  vec2 aside = vec2(dot(V, side), dot(V, cross(way, side)));
  float off = length(aside);
  float clear = ahead < 0.0 ? 1.0 : smoothstep(0.45, 1.05, off);
  vec2 round_ = aside / max(off, 0.2);
  // How far along the hull the ray passes the air that streams by it.
  float along = ahead / max(off, 0.25);
  vec4 n = noise4(vec3(round_ * 2.2, along * 0.5 + time * 1.1));
  vec4 m = noise4(vec3(round_ * 7.0 + 0.8 * n.yz, along * 0.9 + time * 2.3));
  vec4 l = noise4(vec3(round_ * 17.0 + 1.5 * m.yz, along * 1.5 + time * 3.6));
  float tongues = smoothstep(0.38, 0.72, 0.35 * n.x + 0.4 * m.x + 0.25 * l.x);
  // However hot it burns, it is about as bright, and never outshines the view.
  vec3 c = airWake(ownAir.w * (0.6 + 0.25 * m.w));
  c *= 0.4 / max(dot(c, vec3(0.2126, 0.7152, 0.0722)), 0.2);
  // Under the drive the ship's own gas shines there too.
  float share = ownUp.w > 0.0 ? 0.3 : 1.5;
  return c * airShown(ownAir.w) * clear * clear * (share * (0.03 + 0.5 * tongues));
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

  // The ships' gas shares one space: each volume's stretch of the ray is found first, then the ray
  // is marched once through them all, every step taking the gas of each volume it is in, so where
  // they overlap their gas mixes as one, whatever their order.
  vec2 span[8];
  vec4 cyl[8];
  float rad[8];
  float stepOf[8];
  // Where the last step lay in the gas, and on the ray (under 0: none yet).
  Place was[8];
  Air airWas[8];
  float last[8];
  // The volumes this ray crosses, in the order it enters them: each step looks only at those it
  // has entered, and stops at the first it has not.
  int hit[8];
  int hits = 0;
  float tStart = 1e30, tEnd = 0.0;
  int budget = 0;
  for (int k = 0; k < 8; k++) {
    span[k] = vec2(1.0, 0.0);
    stepOf[k] = 1e30;
    last[k] = -1.0;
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
  if (ownUp.w > 0.0) light = ownGas(V, dist, T);
  if (ownAir.w > 0.0) light += ownBurn(V);
  if (tStart < tEnd) {
    float t = tStart, before = tStart;
    for (int i = 0; i < 96; i++) {
      // Done once through, or once the gas hides what lies behind it.
      if (t > tEnd || i >= budget || T < 0.03) break;
      float dt = 1e30, next = 1e30, ext = 0.0;
      vec3 glow = vec3(0.0);
      bool inside = false;
      float lowest = 1e30;
      for (int j = 0; j < 8; j++) {
        if (j >= hits) break;
        int k = hit[j];
        if (t < span[k].x) {
          // Not entered yet, nor any after it.
          next = span[k].x;
          break;
        }
        if (t > span[k].y) continue;
        inside = true;
        dt = min(dt, stepOf[k]);
        vec3 p = V * t;
        vec3 F = hullFwd[k].xyz, U = hullUp[k].xyz, off = p - hullPos[k].xyz;
        // Mesh space: x right, y up, z toward the tail.
        vec3 R = cross(F, U);
        vec3 lp = vec3(dot(off, R), dot(off, U), -dot(off, F)) / hullPos[k].w;
        if (volumeLook[k].x <= 0.0) {
          vec3 way = airWayOf(k);
          Air a = airAt(k, lp, way);
          if (last[k] >= 0.0) {
            Air b = airWas[k];
            vec3 c;
            float e = struckAir(k, b, a, way, c);
            float near = t / (t + 1.5 * hullSpan[k].z * hullPos[k].w);
            e *= near * near;
            ext += e;
            glow += e * c;
          }
          airWas[k] = a;
          last[k] = t;
          lowest = min(lowest, min(a.lift / (3.0 * airLook[k].x), a.back < -airHalf(way, k) ? 9.0 : length(a.across) * 0.9));
          continue;
        }
        Place g = placeOf(k, lp, vec3(dot(V, R), dot(V, U), -dot(V, F)));
        if (last[k] < 0.0) {
          was[k] = g;
          last[k] = t;
        }
        Place f = was[k];
        vec3 c;
        float e = hullGas(k, V * last[k], f, p, g, cyl[k], rad[k], c);
        was[k] = g;
        last[k] = t;
        lowest = min(lowest, g.height);
        // Gas right before the eye doesn't fog the view.
        float near = t / (t + 1.5 * hullSpan[k].z * hullPos[k].w);
        e *= near * near;
        ext += e;
        glow += e * c;
      }
      // Between the volumes: on to the next.
      if (!inside) {
        if (next >= 1e30) break;
        t = next;
        before = t;
        continue;
      }
      if (ext > 0.0) {
        float a = 1.0 - exp(-ext * (t - before));
        light += T * a * glow / ext;
        T *= 1.0 - 0.35 * a;
      }
      before = t;
      if (t >= tEnd) break;
      // Longer and longer outside every ship's front: a sudden change of step would show as an edge in the gas.
      // The last ends where the ray does.
      t = min(t + mix(1.0, march.y, smoothstep(1.2, 2.4, lowest)) * dt, tEnd);
    }
  }
  // The hull the ray ends on, still hot.
  for (int j = 0; j < 8; j++) {
    if (j >= hits) break;
    int k = hit[j];
    if (airLook[k].z <= 0.0 || dist > span[k].y * 1.001) continue;
    vec3 F = hullFwd[k].xyz, U = hullUp[k].xyz, off = V * dist - hullPos[k].xyz;
    light += T * hotHull(k, vec3(dot(off, cross(F, U)), dot(off, U), -dot(off, F)) / hullPos[k].w);
  }
  outColor = vec4(light, T);
}
