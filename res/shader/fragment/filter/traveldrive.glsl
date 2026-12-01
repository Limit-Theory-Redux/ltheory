#include filter
#include math

// Travel drive overlay: star streaks radiating from a point in front of the
// ship, clear of the circle (the ring) round it, added on top of the picture
// (RenderCoreSystem:travelDrive). The ring itself is not drawn.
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
  // pulled in toward it as the charge fills.
  vec2 bend = vec2(0.0);
  if (charge > 0.0) {
    float haze = sin(dist * 90.0 - time * 14.0) * sin(atan(dirA.y, dirA.x) * 7.0 + time * 3.0);
    float zone = exp(-dist * 4.0) * smoothstep(0.02, 0.08, dist);
    bend += outward * (0.004 * haze - 0.012 * charge) * zone * charge;
  }
  vec2 suv = uv + vec2(bend.x / aspect, bend.y);
  vec3 scene = texture(src, suv).xyz;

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

    // Streaks radiate outward, clear of the ship (none within ringRadius), stronger at edges
    float radialFade = smoothstep(ringRadius, ringRadius + 0.25, dist) * smoothstep(0.8, 0.4, dist);
    streaks = (streak1 * 0.5 + streak2 * 0.3 + streak3 * 0.2) * radialFade * speedFactor * intensity;
  }

  vec3 streakColor = vec3(0.7, 0.85, 1.0);  // near-white streaks
  vec3 finalColor = streakColor * streaks;

  // The streaks are in the world, ahead of the ship: whatever is closer (the
  // ship, a rock) hides them. 0 = nothing drawn there (cleared), so far away.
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
