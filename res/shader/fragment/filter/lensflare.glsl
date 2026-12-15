#include fragment
#include math

// Screen-space lens flare: anamorphic streaks, diffraction spikes, central glow, ghost chain along the
// screen-center axis, an iris halo and veiling glare - the artifacts a real camera lens produces for a
// bright in-frame source.
//
// Params: lightPos (UV, y-down), lightColor (linear), streakColor (the anamorphic streak's, linear),
// intensity (0..~2), screenSize (pixels), xStreak (0-1 diagonal streaks), ghosts (0-1 ghost-chain
// strength), halo (0-1 ring strength), streak (0-1 the anamorphic streak's length and width), spikes
// (0-1 the diffraction spikes), size (the light's apparent radius, screen heights), veil (0-1 glare
// over the whole frame).

#group 2
layout(std140) uniform Params {
    vec2 lightPos;
    vec2 screenSize;
    vec3 lightColor;
    float intensity;
    vec3 streakColor;
    float xStreak;
    float ghosts;
    float halo;
    float streak;
    float spikes;
    float size;
    float veil;
};

// One ghost disc: soft-edged circle at position p with radius r (screen heights), round on any screen.
float ghostDisc(vec2 uv, vec2 p, float r, float aspect) {
  return smoothstep(r, r * 0.55, length((uv - p) * vec2(aspect, 1.0)));
}

// A diffraction spike along `axis` (unit, aspect-corrected) from the light, at `d` (aspect-corrected)
// from it: thin, widening a little and fading along its length, `stretch` times as long.
float spike(vec2 d, vec2 axis, float stretch) {
  float along = abs(dot(d, axis));
  float across = abs(d.x * axis.y - d.y * axis.x);
  float width = 0.0016 + along * 0.006;
  return exp(-across / width) * exp(-along * 3.0 / stretch) / (1.0 + along * 10.0 / stretch);
}

void main() {
  vec2 screenUV = vec2(gl_FragCoord.x / screenSize.x, 1.0 - gl_FragCoord.y / screenSize.y);
  vec2 center = lightPos;
  vec2 dir = screenUV - center;

  // In screen heights, so round shapes stay round on any screen.
  float aspect = screenSize.x / screenSize.y;
  vec2 dirA = vec2(dir.x * aspect, dir.y);
  float distA = length(dirA);

  // --- Anamorphic horizontal streak: longer and wider for a brighter light (`streak`; at 1 the
  // classic streak) ---
  float st = clamp(streak, 0.0, 1.2);
  float sw = 0.6 + 0.4 * st;
  float hStreak = exp(-abs(dir.y * aspect) * 120.0 / sw)
              * 1.0 / (1.0 + abs(dir.x) * 2.5 / sw)
              * intensity * 0.35 * st;

  // Secondary thinner streak
  float rotY = dir.x * 0.05 + dir.y * 0.9987;
  float rotX = dir.x * 0.9987 - dir.y * 0.05;
  float hStreak2 = exp(-abs(rotY * aspect) * 200.0 / sw)
               * 1.0 / (1.0 + abs(rotX) * 4.0 / sw)
               * intensity * 0.12 * st;

  // --- X-shaped diagonal streaks (only at close range / high intensity) ---
  float xStreakVal = 0.0;
  if (xStreak > 0.0) {
    float cos45 = 0.7071;
    float sin45 = 0.7071;

    float d1y = -dir.x * sin45 + dir.y * cos45;
    float d1x =  dir.x * cos45 + dir.y * sin45;
    float xs1 = exp(-abs(d1y * aspect) * 80.0) * 1.0 / (1.0 + abs(d1x) * 3.0);

    float d2y = dir.x * sin45 + dir.y * cos45;
    float d2x = dir.x * cos45 - dir.y * sin45;
    float xs2 = exp(-abs(d2y * aspect) * 80.0) * 1.0 / (1.0 + abs(d2x) * 3.0);

    xStreakVal = (xs1 + xs2) * xStreak * intensity * 0.2;
  }

  // --- Diffraction spikes: six from a hexagonal aperture, long and short in turn, their colours
  // splitting along them (red reaches farther than blue) ---
  vec3 spikeAcc = vec3(0.0);
  if (spikes > 0.0) {
    for (int k = 0; k < 6; ++k) {
      float a = float(k) * (PI / 3.0) + 0.26;
      vec2 axis = vec2(cos(a), sin(a));
      // One side of the line only: each of the six its own length.
      if (dot(dirA, axis) < 0.0) continue;
      float len = (k % 2 == 0) ? 1.0 : 0.55;
      spikeAcc += vec3(spike(dirA, axis, len * 1.15), spike(dirA, axis, len), spike(dirA, axis, len * 0.85));
    }
    spikeAcc *= spikes * intensity * 4.0;
  }

  // --- Central glow: as wide as a larger disc, and fainter round it (the disc is its own light) ---
  float core = 1.0 / 300.0 + size * size;
  float glow = core / (core + distA * distA) * intensity * 0.5 / (1.0 + size * 8.0);

  // --- Ghost chain: reflections bouncing between lens elements appear
  // mirrored through the screen center at fixed fractions of the
  // light-to-center vector. Varied radii and subtle per-ghost tint. ---
  vec3 ghostAcc = vec3(0.0);
  if (ghosts > 0.0) {
    vec2 toCenter = vec2(0.5) - center;
    // fraction, radius (in screen heights), tint multiplier
    vec2 g0 = center + toCenter * 0.35;  float r0 = 0.030;
    vec2 g1 = center + toCenter * 0.65;  float r1 = 0.018;
    vec2 g2 = center + toCenter * 0.90;  float r2 = 0.050;
    vec2 g3 = center + toCenter * 1.25;  float r3 = 0.024;
    vec2 g4 = center + toCenter * 1.60;  float r4 = 0.070;
    ghostAcc += vec3(1.00, 0.85, 0.60) * ghostDisc(screenUV, g0, r0, aspect) * 0.16;
    ghostAcc += vec3(0.70, 0.90, 1.00) * ghostDisc(screenUV, g1, r1, aspect) * 0.12;
    ghostAcc += vec3(1.00, 0.60, 0.35) * ghostDisc(screenUV, g2, r2, aspect) * 0.08;
    ghostAcc += vec3(0.60, 1.00, 0.75) * ghostDisc(screenUV, g3, r3, aspect) * 0.10;
    ghostAcc += vec3(0.95, 0.80, 1.00) * ghostDisc(screenUV, g4, r4, aspect) * 0.06;
    // Tinted halfway toward the light's own colour
    ghostAcc *= ghosts * intensity * mix(vec3(1.0), lightColor, 0.5);
  }

  // --- Iris halo: bright ring centered midway through the flip ---
  vec3 haloAcc = vec3(0.0);
  if (halo > 0.0) {
    vec2 haloCenter = mix(center, vec2(0.5), 0.5);
    vec2 hd = screenUV - haloCenter;
    hd.x *= aspect;
    float haloDist = length(hd);
    float ring = exp(-pow((haloDist - 0.42) / 0.05, 2.0));
    haloAcc = mix(vec3(1.0, 0.85, 0.65), lightColor, 0.5) * ring * 0.10 * halo * intensity;
  }

  // Chromatic separation on streaks
  vec3 streakRGB;
  streakRGB.r = (hStreak + xStreakVal) * 1.1 + hStreak2;
  streakRGB.g = (hStreak + xStreakVal) * 0.95 + hStreak2 * 0.9;
  streakRGB.b = (hStreak + xStreakVal * 0.7) * 0.8 + hStreak2 * 0.85;

  vec3 flare = lightColor * (glow + spikeAcc) + streakColor * streakRGB + ghostAcc + haloAcc;

  // Smooth overall falloff
  flare *= smoothstep(1.5, 0.0, distA);

  // --- Veiling glare: the light scattered in the lens over the whole frame, most round the light ---
  flare += lightColor * veil * (0.12 + 0.6 * exp(-distA * 2.5));

  outColor = vec4(flare, 1.0);
}
