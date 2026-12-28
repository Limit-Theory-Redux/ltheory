#include fragment
#include math
#include lattice_noise
#include glow_capsule

// A shot (its head and the streak behind it) or a muzzle flash, on the quad vertex/billboard/shot
// cuts to its outline. In empty space a shot leaves no wake and burns no air: a streak is what it
// crossed while the eye looked, and what a gun or a motor blows out flies straight on, opens evenly
// and thins. Its light is spread round a segment in space (include/glow_capsule), so it
// holds from every side, down its flight too. Its look follows its style
// (`Enums.Weapon.ProjectileStyle`; a muzzle flash's is its shot's, past STYLE_MUZZLE); drawn additively, so the
// bloom pass turns its brightest parts into glow. Below a few pixels every style is a plain point and line of its
// colour.

// the head against the eye, its size
flat in vec4 vHead;
// down the streak, its length
flat in vec4 vBack;
// style, the streak's half width, seed, brightness
flat in vec4 vLook;
// across the streak as seen from the eye, the head's size in pixels
flat in vec4 vSide;
flat in vec3 vColor;
// how far through its life a flash is (0 .. 1)
flat in float vSince;
in float vFog;

#define style (vLook.x)
#define seed (vLook.z)
#define color (vColor)

#define STYLE_BOLT 0.0
#define STYLE_PLASMA 1.0
#define STYLE_SLUG 2.0
#define STYLE_TRACER 3.0
#define STYLE_ION 4.0
#define STYLE_MISSILE 5.0
#define STYLE_TORPEDO 6.0
#define STYLE_WAVE 7.0
#define STYLE_MUZZLE 10.0

// The head's size in pixels below which its detail is left out.
#define DETAIL_PIXELS 5.0

// Smooth noise in 0..1, a cell a unit.
float cells(float x, float y, float z) { return valueNoise3(ivec3(0), vec3(x, y, z), 5u); }
// One value in 0..1 for a whole number and the shot.
float pick(float n) { return latticeValue(ivec3(int(n), int(seed * 64.0), 0), 3u); }

bool isStyle(float s) { return abs(style - s) < 0.5; }

// What a gun lets out as it fires, at a point `ahead` of the muzzle and `off` the line of fire (`x` its
// side), all in the flash's length; `r` from the muzzle in the flash's sizes, `p` across the screen
// there; `now` how far through its life it is.
vec3 muzzleFlash(float kind, float ahead, float off, float x, float r, vec2 p, float now, float pixels) {
  vec3 hue = color / max(max(color.r, max(color.g, color.b)), 1e-3);
  float out_ = sqrt(ahead * ahead + off * off);  // from the muzzle
  // Off the line of fire, its side signed; past a right angle behind the muzzle.
  float turn = atan(off, max(ahead, 1e-5)) * (x < 0.0 ? -1.0 : 1.0);
  float left = 1.0 - now;
  float reach = 0.12 + 0.88 * now;               // how far its first gas has flown
  float q = out_ / reach;                        // a place in the gas: it keeps it as the gas flies
  float thin = 1.0 / (1.0 + 14.0 * now * now);
  float throat = exp(-r * 12.0) * left * left;
  if (abs(kind - STYLE_TRACER) < 0.5) {
    // Powder gas let out into nothing: a fan half round the muzzle, in streaks that fly straight out,
    // yellow-white, then orange, then gone.
    float streak = 0.45 + 1.1 * cells(turn * 7.0 + seed, seed * 3.0, 0.5) * cells(turn * 17.0, seed, 3.5);
    float fan = exp(-pow2(turn / 0.55)) * exp(-pow2(q * 1.5)) * smoothstep(0.0, 0.12, q);
    vec3 hot = mix(glowHot(hue, 0.6), hue * vec3(1.0, 0.55, 0.3), saturate(now * 1.6 + q * 0.4));
    return hot * fan * streak * thin * 2.2 + glowHot(hue, 0.85) * throat * 4.5;
  }
  if (abs(kind - STYLE_SLUG) < 0.5) {
    // A rail gun's armature, boiled to plasma: a needle shot after the slug, and drops of metal in a
    // narrow spray.
    float needle = exp(-pow2(turn / 0.055)) * exp(-pow2(q * 1.15));
    float mist = exp(-pow2(turn / 0.22)) * exp(-pow2(q * 1.8));
    float lane = floor(turn * 34.0);
    float speed = 0.35 + 0.65 * pick(lane + 40.0);
    float drop_ = step(0.45, pick(lane + 90.0)) * exp(-pow2((fract(turn * 34.0) - 0.5) * 5.0))
               * exp(-pow2((out_ / reach - speed) * 14.0)) * exp(-pow2(turn / 0.4));
    return glowHot(hue, 0.7) * needle * thin * 3.0 + hue * mist * thin * 0.8
         + vec3(1.0, 0.62, 0.28) * drop_ * left * 2.6 + glowHot(hue, 0.95) * throat * 6.0;
  }
  if (abs(kind - STYLE_PLASMA) < 0.5) {
    // A smoke ring of plasma: a hollow puff that leaves with the bolt and opens as it goes.
    float puff = exp(-pow2((q - 0.62) * 6.0)) * exp(-pow2((abs(turn) - 0.34) * 6.5));
    float churn = 0.5 + cells(turn * 6.0 + seed, q * 4.0, seed);
    float core = exp(-pow2(turn / 0.3)) * exp(-pow2(q * 2.2));
    return hue * puff * churn * thin * 2.2 + glowHot(hue, 0.4) * core * thin * 1.1 + glowHot(hue, 0.7) * throat * 4.0;
  }
  if (abs(kind - STYLE_ION) < 0.5) {
    // The charge that didn't go with the bolt jumps back to the barrel in arcs.
    float angle = atan(p.y, p.x);
    float strike = floor(now * 5.0) * 13.0 + seed;
    float arcs = 0.0;
    for (int i = 0; i < 3; i++) {
      float fi = float(i);
      float heading = TAU * pick(strike + fi * 7.0);
      float bend = 0.9 * (cells(r * 6.0, strike, fi) - 0.5) + 0.5 * (cells(r * 17.0, strike, fi + 9.0) - 0.5);
      float side = angle - heading - bend;
      arcs += step(0.0, cos(side)) * exp(-pow2(sin(side) * r / max(0.02, 1.2 / pixels)));
    }
    return glowHot(hue, 0.8) * arcs * saturate(1.0 - r * 1.1) * left * 2.4 + hue * exp(-r * 4.0) * left * 1.3
         + glowHot(hue, 0.7) * throat * 3.0;
  }
  if (abs(kind - STYLE_WAVE) < 0.5) {
    // Two rings of field run out ahead of the wave, opening.
    float rings = exp(-pow2((q - 0.85) * 10.0)) + 0.6 * exp(-pow2((q - 0.5) * 12.0));
    float gate = exp(-pow2(turn / 0.6)) * (0.55 + 0.45 * cos(turn * 14.0 + seed));
    return (hue * rings * gate * 1.8 + hue * exp(-q * q * 4.0) * exp(-pow2(turn / 0.5)) * 0.5) * thin
         + glowHot(hue, 0.6) * throat * 3.0;
  }
  if (kind > STYLE_ION + 0.5) {
    // A missile's launch charge: a soft cloud of burnt gas pushed out of the tube with it.
    float cloud = 0.4 + 1.2 * cells(turn * 5.0 + seed, q * 2.5, seed) * cells(turn * 11.0, q * 5.0, seed + 5.0);
    float body = exp(-pow2(turn / 0.7)) * exp(-pow2(q * 1.4)) * cloud;
    return mix(glowHot(hue, 0.4), hue * vec3(0.8, 0.5, 0.35), saturate(now * 1.5)) * body * thin * 1.5
         + glowHot(hue, 0.7) * throat * 3.0;
  }
  // A laser lets out no gas: its lens flares, and the first of the pulse shows as a short lance.
  float lance = exp(-pow2(turn / 0.05)) * pow(saturate(1.0 - out_), 2.0) * left;
  float lens = exp(-pow2(r * 3.4)) * left;
  return glowHot(hue, 0.6) * lance * 1.6 + hue * lens * 1.1 + glowHot(hue, 0.9) * throat * 4.0;
}

void main() {
  vec3 d = normalize(pos - eye);
  GlowRay g = glowRay(vHead.xyz, vBack.xyz, vBack.w, d, 1.8);
  float r = length(g.start) / vHead.w;                  // from the head's centre, in its sizes
  float across = max(vLook.y, 1e-7);
  float x = dot(g.off, vSide.xyz) / across;             // across the streak, in its half widths
  float s = length(g.off) / across;                     // from the streak, all round it
  float t = vBack.w > 0.0 ? g.along / vBack.w : 0.0;    // 0 at the head, 1 at the streak's end
  float along = g.along / across;                       // the same in half widths: patterns keep their pitch
  float time = shaderTime;

  float point = exp(-sqrt(320.0 * r));     // a pin-point core
  float glow = exp(-sqrt(48.0 * r));       // a soft halo
  float edge = saturate(1.0 - r);          // the head's light ends within its quad
  float left = max(1.0 - t, 0.0);
  // The streak's half width in pixels where the ray passes it.
  float there = length(vHead.xyz + vBack.xyz * g.along);
  float width = vSide.w * across / vHead.w * length(vHead.xyz) / max(there, 1e-9);
  // The streak's own light starts behind the head and ends before the quad does.
  float strip = saturate(1.2 - s) * (vBack.w > 0.0 ? 1.0 : 0.0) * g.depth;
  // Where it passed close to the eye it swept over its pixels fastest, and left the least light there.
  strip *= pow2(there / (there + 0.6 * vBack.w));
  vec3 c = vec3(0.0);
  vec3 streak = vec3(0.0);

  if (style > STYLE_MUZZLE - 0.5) {
    vec2 p = vec2(dot(g.start, mViewInv[0].xyz), dot(g.start, mViewInv[1].xyz));
    // Nothing of it shows behind the muzzle.
    float ahead = exp(-pow2(g.past / across * 6.0) * step(g.along, 1e-7));
    float off = length(g.off);
    c = muzzleFlash(style - STYLE_MUZZLE, t, off / vBack.w, dot(g.off, vSide.xyz) / vBack.w, r, p, vSince, vSide.w);
    float rim = saturate((1.2 - s) * 2.5);
    outColor = vec4(c * (max(rim * ahead, edge) * vLook.w * vFog), 0.0);
    return;
  }
  if (vSide.w < DETAIL_PIXELS) {
    c = glowHot(color, 0.6) * point * 4.5 + color * glow * 0.9;
    streak = glowHot(color, 0.6) * glowLine(s, 6.0, width) * 1.6 + color * glowLine(s, 2.3, width) * 0.4;
    streak *= left * left;
  } else if (isStyle(STYLE_BOLT)) {
    c = glowHot(color, 0.7) * point * 5.0 + color * glow * 0.9;
    // White hot where it is newest, the colour round it and further back.
    float core = glowLine(s, mix(5.0, 9.0, t), width);
    streak = (glowHot(color, 0.75 * left) * core * 2.8 + color * exp(-pow2(s * 2.2)) * 0.6) * left * sqrt(left);
  } else if (isStyle(STYLE_PLASMA)) {
    // A churning glob: filaments roll round its rim, a hot core sits inside.
    vec3 q = g.start / vHead.w;
    float churn = cells(q.x * 5.0 + seed, q.y * 5.0 - time * 5.0, q.z * 5.0 + time * 2.0);
    float rim = exp(-pow2((r - 0.30 - 0.10 * churn) * 9.0));
    float body = exp(-pow2(r * 3.2)) * (0.6 + 0.8 * churn);
    c = glowHot(color, 0.5) * body * 2.2 + color * rim * (0.6 + churn) + color * glow * 0.6;
    c += glowHot(color, 0.85) * exp(-pow2(r * 9.0)) * 2.5;
    // Its wake frays and widens behind it.
    float fray = cells(along * 0.8 - time * 18.0, x * 2.0, seed);
    float w = mix(0.35, 0.9, t) * (0.7 + 0.6 * fray);
    streak = (glowHot(color, 0.4) * exp(-pow2(s * 5.0)) * 1.2 + color * (0.35 + 1.1 * fray))
           * exp(-pow2(s / w)) * left * left;
  } else if (isStyle(STYLE_SLUG)) {
    // Metal white-hot from the rails, crossing the view in one clean line; the vapour it sheds glows
    // round the newest of it.
    c = glowHot(color, 0.9) * point * 6.5 + color * glow * 0.5;
    streak = glowHot(color, 0.85) * glowLine(s, 9.0, width) * 2.4 * pow(left, 1.3)
           + color * exp(-pow2(s * 2.4)) * 0.45 * left * left * left;
  } else if (isStyle(STYLE_TRACER)) {
    // Burning compound: it flickers, and its line breaks up as it cools.
    float flicker = 0.75 + 0.25 * pick(floor(time * 40.0));
    c = (glowHot(color, 0.6) * point * 4.0 + color * glow * 0.7) * flicker;
    float grain = 0.6 + 0.4 * cells(along * 1.7 - time * 30.0, 0.5, seed);
    streak = (glowHot(color, 0.6 * left) * glowLine(s, 7.0, width) * 2.0 + color * exp(-pow2(s * 2.5)) * 0.35)
           * mix(1.0, grain, t) * left * left;
  } else if (isStyle(STYLE_ION)) {
    // A crackling orb: a bright shell, arcs that flick round it and a cool core.
    vec2 p = vec2(dot(g.start, mViewInv[0].xyz), dot(g.start, mViewInv[1].xyz));
    float angle = atan(p.y, p.x);
    float shell = exp(-pow2((r - 0.42) * 12.0));
    float arcs = 0.0;
    for (int i = 0; i < 2; i++) {
      float fi = float(i);
      float a = angle * (1.0 + fi) + time * (7.0 + 5.0 * fi) + seed + fi * 2.1;
      // Struck anew many times a second, the wander finer than the arc is long.
      int strike = int(time * (18.0 + 7.0 * fi));
      float bolt = valueNoise3(ivec3(strike * 17), vec3(vec2(cos(a), sin(a)) * 3.0, seed), 5u);
      arcs += exp(-pow2((r - 0.42 - 0.45 * (bolt - 0.5)) * 30.0)) * smoothstep(0.35, 0.6, bolt);
    }
    c = color * shell * 1.4 + glowHot(color, 0.8) * arcs * 2.2 + glowHot(color, 0.4) * exp(-pow2(r * 4.0)) * 1.4
      + color * glow * 0.8;
    // A faint wake crossed by short jagged sparks.
    float jag = cells(along * 2.0, floor(time * 30.0) + 0.5, seed);
    float spark = exp(-pow2((x - (jag - 0.5) * 1.2) * 12.0)) * smoothstep(0.55, 0.7, jag);
    streak = color * exp(-pow2(s * 2.5)) * left * left * 0.7 + glowHot(color, 0.8) * spark * left * 1.5;
  } else if (isStyle(STYLE_MISSILE) || isStyle(STYLE_TORPEDO)) {
    // The motor's fire: white-hot at the nozzle, and the gas from it, which opens wide with no air to
    // hold it, in its colour.
    float flicker = 0.86 + 0.14 * pick(floor(time * 50.0));
    c = (glowHot(color, 0.8) * point * 6.0 + color * glow * 1.1) * flicker;
    if (isStyle(STYLE_TORPEDO)) {
      // A torpedo's warhead pulses on its own beat.
      c += vec3(1.0, 0.25, 0.15) * exp(-pow2((r - 0.55) * 10.0)) * (1.4 + 0.8 * sin(time * 9.0 + seed));
    }
    // Looked at from its end the whole jet lies along the ray: its middle stands for it.
    float end = smoothstep(0.88, 0.99, abs(dot(d, vBack.xyz)));
    float down = mix(t, 0.3, end);
    float rest = 1.0 - down;
    float w = mix(0.12, 1.0, down);
    // Seen from any side but its end, it is out where its quad ends.
    rest *= sqrt(mix(smoothstep(0.0, 0.35, left), 1.0, smoothstep(0.97, 0.998, abs(dot(d, vBack.xyz)))));
    float surge = 0.8 + 0.4 * cells(down * 6.0 - time * 30.0, 0.5, seed);
    float lanes = 0.7 + 0.6 * cells(x / w * 4.0, 0.5, seed * 3.0);
    streak = (glowHot(color, 0.75) * exp(-pow2(s / w * 3.0)) * exp(-down * 7.0) * 2.6
           + color * exp(-pow2(s / w * 1.7)) * lanes * 0.22 / w) * rest * rest * surge;
  } else {
    // A spinning ring broken into segments, a faint disc inside.
    vec2 p = vec2(dot(g.start, mViewInv[0].xyz), dot(g.start, mViewInv[1].xyz));
    float angle = atan(p.y, p.x);
    float ring = exp(-pow2((r - 0.62) * 14.0));
    float segments = 0.55 + 0.45 * sin(angle * 6.0 - time * 14.0 + seed);
    float inner = exp(-pow2((r - 0.3) * 10.0)) * (0.5 + 0.5 * sin(angle * 3.0 + time * 9.0));
    c = glowHot(color, 0.6) * ring * segments * 2.4 + color * inner * 0.9 + color * glow * 0.5;
    // Bands that run back along its wake.
    float ripple = 0.5 + 0.5 * sin(along * 2.2 - time * 30.0);
    streak = color * exp(-pow2(s * 1.4)) * left * left * (0.25 + 0.75 * ripple) * 0.4;
  }

  c = c * edge + streak * strip;
  outColor = vec4(c * vLook.w * vFog, 0.0);
}
