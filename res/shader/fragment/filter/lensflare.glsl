#include fragment
#include math

// Screen-space lens flare & solar bloom: multi-stage radiant corona glow,
// wide anamorphic streaks, diffraction starburst, ghost chain, and iris halo.
//
// Params: lightPos (UV, y-down), lightColor (linear), intensity (0..~3),
// screenSize (pixels), xStreak (0-1 diagonal streaks), ghosts (0-1
// ghost-chain strength), halo (0-1 ring strength), coverBefore and
// coverRadius (what of the scene hides the light, see lightShowing()).

#group 2
layout(std140) uniform Params {
    vec2 lightPos;
    vec2 screenSize;
    vec3 lightColor;
    float intensity;
    float xStreak;
    float ghosts;
    float halo;
    float coverBefore; // the scene hides the light where it is nearer than this (0: nothing does)
    float coverRadius; // the light's disc on screen, in screen heights
};

#group 3
uniform sampler2D sceneDepth; // the opaque pass's linear depth (zBufferL), 0 where it drew nothing

// The share of the light's disc that nothing in the scene covers: a hull,
// a rock or a station in front of the star hides its flare as it hides the
// star, pixel for pixel, however near the camera it is.
float lightShowing() {
  if (coverBefore <= 0.0) return 1.0;
  float aspect = screenSize.x / screenSize.y;
  // The depth buffer's rows run up the screen, lightPos.y down it
  vec2 at = vec2(lightPos.x, 1.0 - lightPos.y);
  float showing = 0.0;
  for (int i = 0; i < 16; i++) {
    // A sunflower of taps over the disc
    float turn = float(i) * 2.39996;
    float r = sqrt((float(i) + 0.5) / 16.0) * coverRadius;
    vec2 tap = at + vec2(cos(turn) / aspect, sin(turn)) * r;
    if (tap.x < 0.0 || tap.x > 1.0 || tap.y < 0.0 || tap.y > 1.0) {
      showing += 1.0;
    } else {
      float depth = textureLod(sceneDepth, tap, 0.0).x;
      showing += (depth <= 0.0 || depth >= coverBefore) ? 1.0 : 0.0;
    }
  }
  return showing / 16.0;
}

// One ghost disc: soft-edged circle at position p with radius r.
float ghostDisc(vec2 uv, vec2 p, float r) {
  return smoothstep(r, r * 0.45, length(uv - p));
}

void main() {
  vec2 screenUV = vec2(gl_FragCoord.x / screenSize.x, 1.0 - gl_FragCoord.y / screenSize.y);
  vec2 center = lightPos;
  vec2 dir = screenUV - center;

  float aspect = screenSize.x / screenSize.y;
  vec2 dirA = vec2(dir.x, dir.y * aspect);
  float distA = length(dirA);

  // --- Multi-stage radiant solar bloom / corona ---
  // 1. Tight incandescent white-hot core
  float coreGlow = 1.0 / (1.0 + distA * distA * 520.0) * intensity * 0.95;
  // 2. Medium solar corona halo
  float midGlow  = 1.0 / (1.0 + distA * distA * 55.0)  * intensity * 0.48;
  // 3. Wide atmospheric light veil conveying sheer stellar magnitude
  float wideGlow = exp(-distA * 3.8) * intensity * 0.22;

  // --- Anamorphic horizontal streak (wide & bright) ---
  float hStreak = exp(-abs(dir.y * aspect) * 95.0)
              * 1.0 / (1.0 + abs(dir.x) * 1.8)
              * intensity * 0.55;

  // Secondary thinner tilted streak
  float rotY = dir.x * 0.045 + dir.y * 0.999;
  float rotX = dir.x * 0.999 - dir.y * 0.045;
  float hStreak2 = exp(-abs(rotY * aspect) * 175.0)
               * 1.0 / (1.0 + abs(rotX) * 3.2)
               * intensity * 0.22;

  // --- Diagonal diffraction starburst spikes ---
  float xStreakVal = 0.0;
  if (xStreak > 0.0) {
    float cos45 = 0.7071;
    float sin45 = 0.7071;

    float d1y = -dir.x * sin45 + dir.y * cos45;
    float d1x =  dir.x * cos45 + dir.y * sin45;
    float xs1 = exp(-abs(d1y * aspect) * 72.0) * 1.0 / (1.0 + abs(d1x) * 2.4);

    float d2y = dir.x * sin45 + dir.y * cos45;
    float d2x = dir.x * cos45 - dir.y * sin45;
    float xs2 = exp(-abs(d2y * aspect) * 72.0) * 1.0 / (1.0 + abs(d2x) * 2.4);

    // Subtle vertical spike for a 6-way starburst feel
    float vSpike = exp(-abs(dir.x) * 130.0) * 1.0 / (1.0 + abs(dir.y * aspect) * 3.5) * 0.45;

    xStreakVal = (xs1 + xs2 + vSpike) * xStreak * intensity * 0.34;
  }

  // --- Ghost chain: reflections bouncing between lens elements ---
  vec3 ghostAcc = vec3(0.0);
  if (ghosts > 0.0) {
    vec2 toCenter = vec2(0.5) - center;
    vec2 g0 = center + toCenter * 0.35;  float r0 = 0.032;
    vec2 g1 = center + toCenter * 0.65;  float r1 = 0.020;
    vec2 g2 = center + toCenter * 0.90;  float r2 = 0.055;
    vec2 g3 = center + toCenter * 1.25;  float r3 = 0.026;
    vec2 g4 = center + toCenter * 1.60;  float r4 = 0.075;
    ghostAcc += vec3(1.00, 0.85, 0.58) * ghostDisc(screenUV, g0, r0) * 0.18;
    ghostAcc += vec3(0.70, 0.90, 1.00) * ghostDisc(screenUV, g1, r1) * 0.14;
    ghostAcc += vec3(1.00, 0.62, 0.32) * ghostDisc(screenUV, g2, r2) * 0.10;
    ghostAcc += vec3(0.60, 1.00, 0.78) * ghostDisc(screenUV, g3, r3) * 0.11;
    ghostAcc += vec3(0.95, 0.80, 1.00) * ghostDisc(screenUV, g4, r4) * 0.07;
    ghostAcc *= ghosts * intensity;
  }

  // --- Iris halo: bright chromatic ring ---
  vec3 haloAcc = vec3(0.0);
  if (halo > 0.0) {
    vec2 haloCenter = mix(center, vec2(0.5), 0.5);
    vec2 hd = screenUV - haloCenter;
    hd.y *= aspect;
    float haloDist = length(hd);
    float ringR = exp(-pow((haloDist - 0.43) / 0.045, 2.0));
    float ringG = exp(-pow((haloDist - 0.42) / 0.045, 2.0));
    float ringB = exp(-pow((haloDist - 0.41) / 0.045, 2.0));
    haloAcc = vec3(ringR * 1.0, ringG * 0.88, ringB * 0.70) * 0.14 * halo * intensity;
  }

  // Chromatic separation on streaks
  vec3 streakColor;
  streakColor.r = (hStreak + xStreakVal) * 1.12 + hStreak2;
  streakColor.g = (hStreak + xStreakVal) * 0.96 + hStreak2 * 0.92;
  streakColor.b = (hStreak + xStreakVal * 0.75) * 0.82 + hStreak2 * 0.88;

  // White-hot core + tinted corona/streaks + optical artifacts
  vec3 coreCol = mix(lightColor, vec3(1.0, 0.98, 0.94), 0.65) * coreGlow;
  vec3 coronaCol = lightColor * (midGlow + wideGlow);
  vec3 flare = coreCol + coronaCol + lightColor * streakColor + ghostAcc + haloAcc;

  // Smooth overall falloff
  flare *= smoothstep(1.8, 0.0, distA);
  flare *= lightShowing();

  outColor = vec4(flare, 1.0);
}
