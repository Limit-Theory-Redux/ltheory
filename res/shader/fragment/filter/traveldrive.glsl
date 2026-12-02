#include filter
#include math
#include noise
#include travel_palette

// Travel drive overlay over the picture (RenderCoreSystem:travelDrive): space
// bends round the way the ship flies while the drive is on, the stars still
// showing through, in one of a few styles (`style`):
//   1 lens tunnel   the view pulled into a tube: the stars behind stretch into
//                   lines toward a faint portal ring ahead, the tube's walls
//                   rippling past in segments, a slight colour split on them
//   2 vortex        space twisted round the axis, harder toward the middle and
//                   turning slowly, the stars smeared into spirals
//   3 refraction    the stars stay sharp but waver through refractive waves
//                   flowing outward along a tube, as through moving glass
//   4 squeeze       the view compressed toward the middle, blue-shifted ahead
//                   and dimmer and redder toward the edges, a thin aberration
//                   ring where the squeeze is strongest
// From the cockpit (`fpStyle`, with `style` 0) the view has a look of its own
// that draws nothing in toward the middle:
//   1 canopy flow   the sheath seen from inside: coloured motes stream out
//                   along the edges and corners, the middle clear, all of it
//                   seen through gently rippling glass, and faint ribbons of
//                   colour sliding past at the sides
//   2 ribbons       a few soft, translucent curtains of colour sliding past at
//                   the sides
//   3 motes         a sparse handful of big, soft, out-of-focus motes drifting
//                   past close by, growing as they near the edges
//   4 colour shift  the stars ahead bluer and brighter, the edges dimmer and
//                   redder, nothing else
// It also shimmers round the ship while the drive spools up, darkens the edges
// a little at speed, and blinks as the drive drops out. The streams of light
// rushing past are the space dust's (effect/dust_streak), in the world.
#group 2
layout(std140) uniform Params {
    float intensity;    // 0-1: overall effect strength (ramps up/down)
    float driveSpeed;   // current travel drive multiplier
    float time;         // seconds
    float aspect;       // screen width / height
    vec2 ringCenter;    // the point ahead on screen, in uv (0..1)
    float ringRadius;   // the clear circle round the ship, share of the screen height
    float flash;        // a blink: white light over the screen, brightest at the centre
    float ringDistance; // game units from the camera to the point ahead
    float charge;       // 0-1: the drive spooling up, the picture shimmers round the centre
    float style;        // the warp's style, 1..4 (0: none)
    float fpStyle;      // the cockpit's look, 1..4 (0: none)
    float warp;         // 0-1: how strongly space bends
};
#group 3
uniform sampler2D depthBuffer;  // distance from the camera (slot 1; `src` is slot 0)

// From the centre (screen heights, the screen's aspect taken out) back to uv.
vec2 toUv(vec2 center, vec2 p) { return center + vec2(p.x / aspect, p.y); }

vec2 rot(vec2 p, float a) {
  float c = cos(a), s = sin(a);
  return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// 1: the lens tunnel.
vec3 lensTunnel(vec2 center, vec2 dirA, float r, float k) {
  // The stars stretch toward the centre: taps back along the ray, longer on the walls.
  float len = k * 0.3 * smoothstep(0.04, 0.5, r);
  vec3 c = vec3(0.0);
  const int TAPS = 14;
  for (int i = 0; i < TAPS; i++) {
    float t = float(i) / float(TAPS - 1);
    vec2 p = dirA * (1.0 - len * t);
    // The walls split the colours a little.
    float split = 0.004 * k * smoothstep(0.15, 0.6, r);
    c.r += texture(src, toUv(center, p * (1.0 + split))).r;
    c.g += texture(src, toUv(center, p)).g;
    c.b += texture(src, toUv(center, p * (1.0 - split))).b;
  }
  c /= float(TAPS);
  // The walls ripple past in segments, faintly.
  float segs = sin(log(max(r, 1e-3)) * 26.0 - time * 18.0);
  c *= 1.0 + 0.08 * k * segs * smoothstep(0.12, 0.6, r);
  // The portal ahead: a thin ring in the drive's colours, turning.
  float R0 = 0.06;
  float ring = exp(-pow((r - R0) / 0.0035, 2.0));
  float a = atan(dirA.y, dirA.x);
  vec3 hue = travelColor(fract(a / TAU + time * 0.05));
  c += hue * ring * 0.12 * k;
  return c;
}

// 2: the vortex.
vec3 vortex(vec2 center, vec2 dirA, float r, float k) {
  float twist = k * 1.6 * exp(-r * 2.5);
  vec3 c = vec3(0.0);
  const int TAPS = 12;
  for (int i = 0; i < TAPS; i++) {
    float t = float(i) / float(TAPS - 1);
    // Smeared back along the turn, so a star draws a spiral arc.
    vec2 p = rot(dirA, twist * (1.0 - 0.35 * t) + time * 0.15 * k * exp(-r * 4.0));
    c += texture(src, toUv(center, p * (1.0 - 0.06 * k * t))).xyz;
  }
  c /= float(TAPS);
  return c;
}

// 3: the refraction tube.
vec3 refraction(vec2 center, vec2 dirA, float r, float k) {
  float a = atan(dirA.y, dirA.x);
  float band = smoothstep(0.06, 0.25, r) * smoothstep(1.1, 0.5, r);
  // Waves flowing outward (log r, so they speed up as they near the edge), round the tube
  // (cos and sin of the angle: no seam).
  vec2 q = vec2(log(max(r, 1e-3)) * 5.0 - time * 3.0, 0.0);
  vec2 ca = vec2(cos(a), sin(a)) * 2.5;
  float n1 = smoothNoise(q + ca);
  float n2 = smoothNoise(q * 1.7 + ca * 1.3 + 17.0);
  vec2 bend = vec2(n1 - 0.5, n2 - 0.5) * 0.03 * k * band;
  vec2 p = dirA + bend;
  vec3 c;
  c.r = texture(src, toUv(center, p + bend * 0.25)).r;
  c.g = texture(src, toUv(center, p)).g;
  c.b = texture(src, toUv(center, p - bend * 0.25)).b;
  // Where the glass is thickest it catches a little of the drive's light.
  float crest = smoothstep(0.62, 0.8, n1) * band;
  c += travelColor(fract(n2 * 3.0)) * crest * 0.025 * k;
  return c;
}

// 4: the squeeze.
vec3 squeeze(vec2 center, vec2 dirA, float r, float k) {
  // Sample farther out than the pixel: what is round the edges is pulled in toward the middle.
  float s = 1.0 + k * 0.9 * r;
  vec3 c;
  c.r = texture(src, toUv(center, dirA * s * (1.0 + 0.02 * k))).r;
  c.g = texture(src, toUv(center, dirA * s)).g;
  c.b = texture(src, toUv(center, dirA * s * (1.0 - 0.02 * k))).b;
  // Blue ahead, dimmer and redder out at the edges.
  float ahead = exp(-r * 4.0);
  c *= mix(vec3(1.0), vec3(0.8, 0.9, 1.35), ahead * k);
  c *= mix(vec3(1.0), vec3(1.1, 0.75, 0.6), smoothstep(0.35, 0.9, r) * k);
  c *= 1.0 - 0.35 * k * smoothstep(0.4, 1.0, r);
  // A thin ring where it squeezes hardest.
  float ring = exp(-pow((r - 0.22) / 0.006, 2.0));
  c += vec3(0.5, 0.7, 1.0) * ring * 0.06 * k;
  return c;
}

// The cockpit's looks. `p` is from the centre in screen heights, `r` its length, `edge` 0 in the
// middle .. 1 in the corners.

// 1: the canopy's flow and its glass.
vec3 canopy(vec2 center, vec2 p, float r, float edge, float k) {
  // The glass: a gentle ripple over the whole view, a little more toward the edges.
  vec2 q = p * 3.0 + vec2(time * 0.7, -time * 0.5);
  vec2 bend = vec2(smoothNoise(q) - 0.5, smoothNoise(q + 31.0) - 0.5) * 0.008 * k * (0.4 + edge);
  vec3 c = texture(src, toUv(center, p + bend)).xyz;
  // The flow: fine lanes round the view, each with motes running out to the frame; only near it.
  float a = atan(p.y, p.x);
  float lanes = 220.0;
  float lx = (a / TAU + 0.5) * lanes;
  float lane = floor(lx);
  float h = fract(sin(lane * 91.7) * 43758.5);
  float across = abs(fract(lx) - 0.5);
  float s = log(max(r, 1e-3)) * (4.0 + 3.0 * h) - time * (2.0 + 2.5 * fract(h * 7.1)) + h * 9.0;
  float kk = fract(s);
  float mote = pow(kk, 6.0) * smoothstep(1.0, 0.97, kk);
  float present = step(0.55, fract(sin((lane + floor(s) * 7.0) * 13.3) * 4375.85));
  float line = 1.0 - smoothstep(0.03, 0.12, across);
  float zone = smoothstep(0.45, 0.95, edge);
  c += travelColor(fract(h * 5.3)) * mote * present * line * zone * 0.5 * k;
  return c;
}

// The ribbons' light.
vec3 ribbonLight(vec2 p, float k) {
  vec3 c = vec3(0.0);
  for (int i = 0; i < 4; i++) {
    float fi = float(i);
    float side = mod(fi, 2.0) < 0.5 ? -1.0 : 1.0;
    // Each curtain comes out of the middle and slides off to its side, over and over.
    float t = fract(time * 0.35 + fi * 0.27);
    float x = side * mix(0.15, 1.2, t * t);
    float wave = 0.08 * sin(p.y * 3.0 + time * 1.3 + fi * 2.0) + 0.04 * sin(p.y * 7.0 - time * 0.9 + fi);
    float d = (p.x - x - wave) / (0.05 + 0.12 * t);
    float curtain = exp(-d * d) * smoothstep(0.0, 0.2, t) * smoothstep(1.0, 0.7, t);
    // Folds along it.
    float fold = 0.6 + 0.4 * sin(p.y * 18.0 + fi * 3.0 + time * 2.0);
    c += travelColor(fract(fi * 0.37 + 0.1)) * curtain * fold * 0.07 * k;
  }
  return c;
}

// 2: the ribbons.
vec3 ribbons(vec2 center, vec2 p, float k) {
  return texture(src, toUv(center, p)).xyz + ribbonLight(p, k);
}

// 3: the drifting motes.
vec3 motes(vec2 center, vec2 p, float k) {
  vec3 c = texture(src, toUv(center, p)).xyz;
  for (int i = 0; i < 28; i++) {
    float fi = float(i);
    vec2 h = fract(sin(vec2(fi * 12.9898, fi * 78.233)) * 43758.5453);
    float t = fract(time * (0.18 + 0.2 * h.x) + h.y);
    // Out from near the middle along its own way, faster and bigger as it comes close.
    float ang = h.x * TAU + fi;
    float dist = 0.08 + 1.1 * t * t * t;
    vec2 at = vec2(cos(ang), sin(ang)) * dist;
    float size = 0.006 + 0.06 * t * t;
    float d = length(p - at) / size;
    // A soft disc with a brighter rim, as an out-of-focus light.
    float disc = smoothstep(1.0, 0.85, d) * (0.5 + 0.5 * smoothstep(0.6, 0.95, d));
    float life = smoothstep(0.0, 0.15, t) * smoothstep(1.0, 0.8, t);
    c += travelColor(fract(h.y * 3.7)) * disc * life * 0.08 * k;
  }
  return c;
}

// 4: the colour shift.
vec3 colourShift(vec2 center, vec2 p, float r, float k) {
  vec3 c = texture(src, toUv(center, p)).xyz;
  float ahead = exp(-r * 3.0);
  c *= mix(vec3(1.0), vec3(0.85, 0.95, 1.45), ahead * k);
  c *= mix(vec3(1.0), vec3(1.1, 0.7, 0.55), smoothstep(0.3, 0.9, r) * k);
  c *= 1.0 - 0.3 * k * smoothstep(0.4, 1.0, r);
  return c;
}

void main() {
  vec2 center = ringCenter;
  vec2 dir = uv - center;

  // In screen heights, so circles are round on any screen shape
  vec2 dirA = vec2(dir.x * aspect, dir.y);
  float dist = length(dirA);
  vec2 outward = dist > 1e-5 ? dirA / dist : vec2(0.0);

  // The picture bends: a heat shimmer round the ship while the drive spools up,
  // pulled in toward it as the charge fills.
  if (charge > 0.0) {
    float haze = sin(dist * 90.0 - time * 14.0) * sin(atan(dirA.y, dirA.x) * 7.0 + time * 3.0);
    float zone = exp(-dist * 4.0) * smoothstep(0.02, 0.08, dist);
    dirA += outward * (0.004 * haze - 0.012 * charge) * zone * charge;
    dist = length(dirA);
  }

  vec3 scene;
  float k = clamp(warp, 0.0, 1.0);
  float edge = clamp(max(abs(dirA.x) / (0.5 * aspect), abs(dirA.y) / 0.5), 0.0, 1.0);
  if (k <= 0.0 || (style < 0.5 && fpStyle < 0.5)) scene = texture(src, toUv(center, dirA)).xyz;
  else if (style < 0.5) {
    if (fpStyle < 1.5) scene = canopy(center, dirA, dist, edge, k) + 0.45 * ribbonLight(dirA, k);
    else if (fpStyle < 2.5) scene = ribbons(center, dirA, k);
    else if (fpStyle < 3.5) scene = motes(center, dirA, k);
    else scene = colourShift(center, dirA, dist, k);
  }
  else if (style < 1.5) scene = lensTunnel(center, dirA, dist, k);
  else if (style < 2.5) scene = vortex(center, dirA, dist, k);
  else if (style < 3.5) scene = refraction(center, dirA, dist, k);
  else scene = squeeze(center, dirA, dist, k);

  vec3 finalColor = vec3(0.0);

  // Vignette darkening at edges when at high speed (tunnel vision)
  float tunnelFactor = clamp((driveSpeed - 10.0) / 80.0, 0.0, 1.0);
  float tunnel = smoothstep(0.7, 0.3, dist) * tunnelFactor * 0.3;
  finalColor += vec3(0.02, 0.03, 0.06) * tunnel;

  // Blink (leaving travel mode)
  finalColor += vec3(0.8, 0.9, 1.0) * flash * (0.35 + 0.65 * exp(-3.0 * dist));

  // It lies in front of the ship: whatever is closer (the ship, a rock) is
  // left as it is. 0 = nothing drawn there (cleared), so far away.
  float sceneDistance = texture(depthBuffer, uv).r;
  if (sceneDistance > 0.0) {
    float behind = smoothstep(0.97 * ringDistance, ringDistance, sceneDistance);
    finalColor *= behind;
    if (behind < 1.0) scene = mix(texture(src, uv).xyz, scene, behind);
  }

  outColor = vec4(scene + finalColor, 1.0);
}
