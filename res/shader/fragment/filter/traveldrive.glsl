#include filter
#include math

// Travel drive overlay: a pulsing ring in front of the ship and star streaks
// from it, added on top of the picture (RenderCoreSystem:travelDrive).
#group 2
layout(std140) uniform Params {
    float intensity;    // 0-1: overall effect strength (ramps up/down)
    float driveSpeed;   // current travel drive multiplier
    float time;         // seconds
    float aspect;       // screen width / height
    vec2 ringCenter;    // the ring on screen, in uv (0..1)
    float ringRadius;   // share of the screen height
    float flash;        // a blink: white light over the screen, brightest at the ring
    float ringDistance; // game units from the camera to the ring
    float charge;       // 0-1: the drive spooling up, the picture shimmers round the ring
    float shock;        // 0-1: the arrival's shockwave, fading as it runs out (0 = none)
    float shockRadius;  // its front, in screen heights from the ring
};
#group 3
uniform sampler2D depthBuffer;  // distance from the camera (slot 1; `src` is slot 0)

void main() {
  vec2 center = ringCenter;
  vec2 dir = uv - center;

  // In screen heights, so the ring is round on any screen shape
  vec2 dirA = vec2(dir.x * aspect, dir.y);
  float dist = length(dirA);
  vec2 outward = dist > 1e-5 ? dirA / dist : vec2(0.0);

  // The picture bends: a heat shimmer round the ship while the drive spools up,
  // pulled in toward it as the charge fills, and the arrival's shockwave, a ring
  // of refraction running outward.
  vec2 bend = vec2(0.0);
  if (charge > 0.0) {
    float haze = sin(dist * 90.0 - time * 14.0) * sin(atan(dirA.y, dirA.x) * 7.0 + time * 3.0);
    float zone = exp(-dist * 4.0) * smoothstep(0.02, 0.08, dist);
    bend += outward * (0.004 * haze - 0.012 * charge) * zone * charge;
  }
  if (shock > 0.0) {
    float x = (dist - shockRadius) / 0.03;
    bend += outward * 0.025 * shock * x * exp(-x * x);
  }
  vec2 suv = uv + vec2(bend.x / aspect, bend.y);
  vec3 scene = texture(src, suv).xyz;
  // The shockwave's front catches the light.
  if (shock > 0.0) {
    float x = (dist - shockRadius) / 0.02;
    scene += vec3(0.5, 0.7, 1.0) * 0.25 * shock * exp(-x * x);
  }

  // --- Energy bubble / shield effect ---
  // Ring that pulses outward from ship
  float pulsedRadius = ringRadius * (1.0 + 0.13 * sin(time * 3.0));
  float ring = exp(-pow((dist - pulsedRadius) * 30.0, 2.0));
  ring *= intensity;

  // Inner glow (stronger when charging)
  float innerGlow = exp(-dist * 8.0) * intensity * 0.3;

  // --- Star streaks (speed lines) when active ---
  float streaks = 0.0;
  if (driveSpeed > 2.0) {
    // Radial lines emanating from center (motion blur effect)
    float angle = atan(dirA.y, dirA.x);
    float speedFactor = min(1.0, (driveSpeed - 2.0) / 50.0);

    // Multiple streak frequencies for variety
    float streak1 = pow(abs(sin(angle * 20.0 + time * 2.0)), 40.0);
    float streak2 = pow(abs(sin(angle * 35.0 - time * 1.5)), 50.0);
    float streak3 = pow(abs(sin(angle * 12.0 + time * 3.0)), 30.0);

    // Streaks radiate outward from the ring (none inside it), stronger at edges
    float radialFade = smoothstep(pulsedRadius, pulsedRadius + 0.25, dist) * smoothstep(0.8, 0.4, dist);
    streaks = (streak1 * 0.5 + streak2 * 0.3 + streak3 * 0.2) * radialFade * speedFactor * intensity;
  }

  // --- Color ---
  // Destiny-inspired: blue-white energy with slight purple tinge
  vec3 chargeColor = vec3(0.3, 0.5, 1.0);   // blue during charge
  vec3 activeColor = vec3(0.6, 0.8, 1.0);   // brighter blue-white when active
  vec3 streakColor = vec3(0.7, 0.85, 1.0);  // near-white streaks

  float speedT = min(1.0, driveSpeed / 50.0);
  vec3 bubbleColor = mix(chargeColor, activeColor, speedT);

  // Slight colour split on the ring
  vec3 ringColorShifted = vec3(
    ring * 1.1,
    ring * 0.95,
    ring * 1.2
  );

  // Edge distortion shimmer
  float shimmer = sin(dist * 60.0 - time * 8.0) * 0.5 + 0.5;
  shimmer = shimmer * shimmer * ring * 0.3;

  vec3 finalColor = bubbleColor * (ringColorShifted + innerGlow + shimmer)
                  + streakColor * streaks;

  // The ring is in the world, in front of the ship: whatever is closer (the
  // ship, a rock) hides it. 0 = nothing drawn there (cleared), so far away.
  float sceneDistance = texture(depthBuffer, uv).r;
  if (sceneDistance > 0.0) {
    finalColor *= smoothstep(0.97 * ringDistance, ringDistance, sceneDistance);
  }

  // Vignette darkening at edges when at high speed (tunnel vision)
  float tunnelFactor = clamp((driveSpeed - 10.0) / 80.0, 0.0, 1.0);
  float tunnel = smoothstep(0.7, 0.3, dist) * tunnelFactor * 0.3;
  finalColor += vec3(0.02, 0.03, 0.06) * tunnel;

  // Blink (leaving travel mode)
  finalColor += vec3(0.8, 0.9, 1.0) * flash * (0.35 + 0.65 * exp(-3.0 * dist));

  outColor = vec4(scene + finalColor, 1.0);
}
