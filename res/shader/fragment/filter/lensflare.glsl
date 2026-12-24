#include fragment
#include math
#include cloud_screen

// The flare of one bright light in an anamorphic lens, added after the tone curve. Such a lens squeezes the
// picture sideways onto the film and it is stretched out again to be shown, so what forms behind its
// cylinders comes out as a tall oval, and what its cylinders themselves reflect is drawn out sideways:
// - the streak, a thin line through the light, its own colour near it, the coating's farther out;
// - the starburst from the edges of the iris's blades, stretched sideways, red reaching farther than blue;
// - ghosts, pictures of the iris reflected between the elements, along the line through the light and the
//   frame's centre, each at its own distance across and up, tinted by the coatings it met, its rim brighter
//   and split into colours, cut off as the light moves off the axis;
// - an arc of split colours across from the light; a glow round it; veiling glare over the frame.
// Every point of a disc makes a streak and a starburst of its own: a small light's are sharp, a large disc's lie
// side by side and melt into the glow round it.
// What lies before the light under a planet's clouds (include/cloud_screen) dims all of it alike.
#group 2
layout(std140) uniform Params {
  vec2 lightPos;      // uv, y down
  vec2 screenSize;    // pixels
  vec3 lightColor;    // linear
  float intensity;    // 0..~2
  vec3 streakColor;   // the streak's far from the light, linear
  float ghosts;       // 0..1
  float halo;         // 0..1 the arc
  float streak;       // 0..1 the streak's length and brightness
  float spikes;       // 0..1 the starburst
  float size;         // the light's apparent radius, screen heights
  float veil;         // 0..1
  float streakLight;  // the streak's own `intensity`
  float behind;       // 1 for a light beyond the clouds in `cloudScreen`
};
#group 3
uniform sampler2D cloudScreen;

// The share of the light the clouds before it let through, over its disc and a little round it, so it fades as a
// cloud's edge crosses it; none where the ground stands before it.
float throughClouds() {
  ivec2 size0 = textureSize(cloudScreen, 0);
  vec2 middle = vec2(lightPos.x, 1.0 - lightPos.y) * vec2(size0) - 0.5;
  float reach = max(0.7 * size * float(size0.y), 1.0);
  float sum = 0.0;
  for (int k = 0; k < 9; ++k) {
    vec2 o = vec2(float(k % 3) - 1.0, float(k / 3) - 1.0) * reach;
    vec4 texel = texelFetch(cloudScreen, clamp(ivec2(round(middle + o)), ivec2(0), size0 - 1), 0);
    sum += cloudOpen(texel) ? saturate(cloudTexel(texel).a) : 0.0;
  }
  return sum / 9.0;
}

float sq(float x) { return x * x; }
vec3 sq3(vec3 x) { return x * x; }

const float kOval = 0.56;   // how wide a tall oval is for its height
const float kSharpTo = 0.002, kMeltedAt = 0.009;   // a light this large (`size`) has a sharp starburst; and none left

// One ghost: at `at` times the light's place (`q0`, screen heights from the centre), its half width and half
// height `r`, seen from `q`.
vec3 ghost(vec2 q, vec2 q0, vec2 at, vec2 r, vec3 tint) {
  vec2 p = (q - q0 * at) / r;
  if (dot(p, p) > 1.6) return vec3(0.0);
  // The iris: eight blades, rounded
  float a = atan(p.y, p.x) + 0.3, blade = PI / 4.0;
  float l = length(p);
  float d = mix(l, l * cos(mod(a, blade) - 0.5 * blade) / cos(0.5 * blade), 0.35);
  vec3 edge = d * vec3(0.975, 1.0, 1.03);
  vec3 body = 1.0 - smoothstep(0.93, 1.0, edge);
  vec3 rim = smoothstep(0.45, 0.97, edge);
  // Cut off by the rim of another element
  float cut = 1.0 - smoothstep(0.95, 1.12, length(p - 0.55 * q0 * sign(at.x)));
  return tint * body * (0.38 + 0.62 * rim * rim) * cut;
}

// A spike of the starburst along `axis` (unit) from the light, at `d` from it: thin, fading along its length.
float spike(vec2 d, vec2 axis, float stretch) {
  float along = dot(d, axis);
  if (along < 0.0) return 0.0;
  float across = abs(d.x * axis.y - d.y * axis.x);
  return exp(-across / (0.0011 + along * 0.004)) * exp(-along * 11.0 / stretch) / (1.0 + along * 24.0 / stretch);
}

void main() {
  float open = behind > 0.5 ? throughClouds() : 1.0;
  if (open <= 0.0) {
    outColor = vec4(0.0, 0.0, 0.0, 1.0);
    return;
  }
  // In screen heights from the frame's centre, so shapes keep theirs on any screen.
  float aspect = screenSize.x / screenSize.y;
  vec2 at = vec2(gl_FragCoord.x / screenSize.x, 1.0 - gl_FragCoord.y / screenSize.y);
  vec2 q = (at - 0.5) * vec2(aspect, 1.0), q0 = (lightPos - 0.5) * vec2(aspect, 1.0);
  vec2 d = q - q0;
  float dist = length(d);
  vec3 flare = vec3(0.0);

  if (streak > 0.0) {
    float st = clamp(streak, 0.0, 1.2);
    // Along it from the disc's edge: a large disc covers none of its length
    float x = max(abs(d.x) - 0.9 * size, 0.0), y = abs(d.y);
    float reach = 0.20 + 0.36 * st;
    float along = reach / (reach + x) * smoothstep(2.4 * st + 0.5, 0.0, x);
    float px = 1.0 / screenSize.y;
    // A line that thins out along its length (dimmer in step once finer than a pixel) in a faint wide one
    // and as tall as the middle of the disc, where its light is brightest, dimmer the taller it is
    float w = 0.0030 / (1.0 + 2.0 * x), shown = max(length(vec2(w, 0.16 * size)), 0.75 * px);
    float near = 0.006 + 0.35 * size, wide = 0.030 + 0.6 * size;
    float line = exp(-sq(y / shown)) * w / shown + 0.16 * exp(-y / near) * 0.006 / near
      + 0.035 * exp(-y / wide) * 0.030 / wide;
    flare += mix(lightColor, streakColor, smoothstep(0.0, 0.35, x)) * line * along * along * streakLight * st * 3.1;
  }

  float sharp = 1.0 - smoothstep(kSharpTo, kMeltedAt, size);
  if (spikes * sharp > 0.0) {
    vec2 s = d * vec2(0.62, 1.0);
    vec3 burst = vec3(0.0);
    for (int k = 0; k < 8; ++k) {
      float a = float(k) * (PI / 4.0) + 0.21;
      vec2 axis = vec2(cos(a), sin(a));
      float len = (k % 2 == 0) ? 1.0 : 0.6;
      burst += vec3(spike(s, axis, len * 1.2), spike(s, axis, len), spike(s, axis, len * 0.8));
    }
    // The fine hairs between them, from what lies on the glass
    float a = atan(s.y, s.x), l = length(s);
    float hair = pow(abs(sin(a * 31.0 + 1.3) * sin(a * 17.0 + 4.0) * sin(a * 7.0)), 5.0);
    burst += 0.35 * hair * exp(-l * vec3(16.0, 19.0, 23.0)) * smoothstep(0.0, 0.02, l);
    flare += lightColor * burst * spikes * sharp * intensity * 2.2;
  }

  // The glow: as wide as a larger disc, and fainter round it (the disc is its own light)
  float core = 1.0 / 300.0 + size * size;
  flare += lightColor * core / (core + dist * dist) * intensity * 0.5 / (1.0 + size * 8.0) * smoothstep(1.5, 0.0, dist);

  if (ghosts > 0.0) {
    vec3 g = vec3(0.0);
    vec2 o = vec2(kOval, 1.0);
    g += ghost(q, q0, vec2( 0.70,  0.62), 0.026 * o, vec3(1.00, 0.72, 0.38)) * 0.150;
    g += ghost(q, q0, vec2( 0.42,  0.35), 0.013 * o, vec3(0.55, 0.85, 1.00)) * 0.200;
    g += ghost(q, q0, vec2( 0.33,  0.27), 0.055 * o, vec3(0.42, 0.55, 1.00)) * 0.060;
    g += ghost(q, q0, vec2(-0.16, -0.12), 0.020 * o, vec3(0.50, 1.00, 0.72)) * 0.110;
    g += ghost(q, q0, vec2(-0.34, -0.30), 0.085 * o, vec3(1.00, 0.55, 0.32)) * 0.045;
    g += ghost(q, q0, vec2(-0.52, -0.46), 0.030 * o, vec3(0.80, 0.55, 1.00)) * 0.100;
    g += ghost(q, q0, vec2(-0.60, -0.55), 0.011 * o, vec3(1.00, 0.90, 0.70)) * 0.180;
    g += ghost(q, q0, vec2(-0.88, -0.80), 0.130 * o, vec3(0.40, 0.70, 1.00)) * 0.038;
    g += ghost(q, q0, vec2(-1.12, -1.02), 0.060 * o, vec3(1.00, 0.62, 0.45)) * 0.050;
    // Reflected by the cylinders: thin and wide
    g += ghost(q, q0, vec2(-0.45, -0.94), vec2(0.34, 0.0045), vec3(0.35, 0.55, 1.00)) * 0.090;
    g += ghost(q, q0, vec2( 0.55,  0.80), vec2(0.20, 0.0035), vec3(0.45, 0.65, 1.00)) * 0.080;
    // On the axis they would all lie on the light
    g *= smoothstep(0.02, 0.18, length(q0));
    flare += g * ghosts * intensity * 1.3 * mix(vec3(1.0), lightColor, 0.5);
  }

  if (halo > 0.0) {
    // Only across from the light, more the farther off the axis it is
    vec2 e = q / vec2(0.80, 1.0);
    float l = length(e), off = length(q0);
    float across = off > 1e-4 ? max(-dot(e, q0) / (max(l, 1e-4) * off), 0.0) : 0.0;
    vec3 band = exp(-sq3((l - vec3(0.435, 0.450, 0.465)) / 0.012));
    flare += band * mix(vec3(1.0), lightColor, 0.4) * pow(across, 6.0) * smoothstep(0.05, 0.35, off) * 0.05 * halo * intensity;
  }

  // Veiling glare: the light scattered in the lens over the whole frame, most round the light
  flare += lightColor * veil * (0.12 + 0.6 * exp(-dist * 2.5));

  outColor = vec4(flare * open, 1.0);
}
