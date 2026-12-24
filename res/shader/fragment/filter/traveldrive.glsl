#include filter
#include math
#include noise
#include travel_palette

// Travel drive overlay over the picture (RenderCoreSystem:travelDrive): space
// bends round the way the ship flies while the drive is on, the stars still
// showing through. Behind the ship the stars stay sharp but waver through
// refractive waves flowing outward along a tube, as through moving glass. From
// the cockpit (`firstPerson`) the edges of the view ripple gently; the gas streaming
// past it is light/travel_volume's.
// It also shimmers round the ship while the drive spools up, darkens the edges
// a little at speed, and blinks as the drive drops out. The streams of light
// rushing past are the space dust's (effect/dust_streak), in the world.
#group 2
layout(std140) uniform Params {
    float driveSpeed;   // current travel drive multiplier
    float time;         // seconds
    float aspect;       // screen width / height
    vec2 ringCenter;    // the point ahead on screen, in uv (0..1)
    float flash;        // a blink: white light over the screen, brightest at the centre
    float ringDistance; // game units from the camera to the point ahead
    float charge;       // 0-1: the drive spooling up, the picture shimmers round the centre
    float firstPerson;  // 1: the view from the cockpit, 0: from behind the ship
    float warp;         // 0-1: how strongly space bends
};
#group 3
uniform sampler2D depthBuffer;  // distance from the camera (slot 1; `src` is slot 0)

// From the centre (screen heights, the screen's aspect taken out) back to uv.
vec2 toUv(vec2 center, vec2 p) { return center + vec2(p.x / aspect, p.y); }

// Behind the ship: the refraction tube.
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

// From the cockpit: a gentle ripple toward the edges of the view. The middle stays still: what is aimed
// at there must lie where its marks are drawn. `p` is from the centre in screen heights, `edge` 0 in the middle .. 1 in the corners.
vec3 ripple(vec2 center, vec2 p, float edge, float k) {
  vec2 q = p * 3.0 + vec2(time * 0.7, -time * 0.5);
  vec2 bend = vec2(smoothNoise(q) - 0.5, smoothNoise(q + 31.0) - 0.5) * 0.011 * k * edge * edge;
  return texture(src, toUv(center, p + bend)).xyz;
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
  if (k <= 0.0) scene = texture(src, toUv(center, dirA)).xyz;
  else if (firstPerson > 0.5) scene = ripple(center, dirA, edge, k);
  else scene = refraction(center, dirA, dist, k);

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
