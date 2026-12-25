#ifndef include_drive_gas
#define include_drive_gas

/* -- The gas a travel drive sweeps up ---------------------------------------------
   A ship under its drive runs into the thin gas between the planets, which is
   stripped of its electrons at the bow and glows. It shines white-blue where it has
   just been struck, in the light of its own ions as it streams away, and, as it
   cools and its electrons find their way back, in ever longer waves: rose, then a
   deep red, then nothing. So its colour tells how long ago the ship was there.

   Usage: #include drive_gas
     driveGas(heat, kind)  its light: heat 1 at the bow .. 0 cold, kind 0..1 what it is
                           made of (0 hydrogen: blue, then rose; 0.5 nitrogen: violet,
                           then magenta; 1 oxygen: cyan, then green-blue)
     driveKind(own, hue)   the kind of one thread of a ship's gas: mostly `own`, the ship's, but
                           never one colour alone (`hue` 0..1, smooth noise from thread to thread)
     driveHeat(age)        how hot it is `age` into a trail's life (0 fresh .. 1 gone)
     veilIntegral(a, b, i, o) the light of a veil between x = a and b, per unit of the way
                           from one to the other: brightest at x = 0, fading over `i` below
                           it and `o` above it. Exact however long that way is, so a sharp
                           edge is never stepped over
     veilMiddle(a, b, i, o) where on that way the middle of that light lies (0 at a .. 1 at b)
----------------------------------------------------------------------------- */

vec3 driveGas(float heat, float kind) {
  vec3 ions = kind < 0.5 ? mix(vec3(0.13, 0.36, 1.10), vec3(0.34, 0.27, 1.05), kind * 2.0)
                         : mix(vec3(0.34, 0.27, 1.05), vec3(0.16, 0.56, 0.80), kind * 2.0 - 1.0);
  vec3 cooling = kind < 0.5 ? mix(vec3(0.95, 0.20, 0.52), vec3(0.80, 0.20, 0.85), kind * 2.0)
                            : mix(vec3(0.80, 0.20, 0.85), vec3(0.16, 0.62, 0.60), kind * 2.0 - 1.0);
  vec3 c = mix(vec3(0.42, 0.07, 0.08), cooling, smoothstep(0.0, 0.3, heat));
  c = mix(c, ions, smoothstep(0.22, 0.6, heat));
  return mix(c, vec3(0.50, 0.86, 1.35), smoothstep(0.62, 1.0, heat));
}

float driveKind(float own, float hue) {
  float k = own + 2.2 * (hue - 0.5);
  // Back from either end, so every kind has its share.
  return 1.0 - abs(1.0 - abs(k));
}

float driveHeat(float age) { return 0.56 * exp(-age * 3.0) + 0.14 * (1.0 - age); }

// The error function, to about 0.0005.
float erf1(float x) {
  float a = abs(x);
  float p = 1.0 + a * (0.278393 + a * (0.230389 + a * (0.000972 + a * 0.078108)));
  p *= p;
  return sign(x) * (1.0 - 1.0 / (p * p));
}

float veilIntegral(float a, float b, float inner, float outer) {
  float d = b - a, m = 0.5 * (a + b);
  if (abs(d) < 0.05 * min(inner, outer)) {
    float x = m / (m < 0.0 ? inner : outer);
    return exp(-x * x);
  }
  float sa = a < 0.0 ? inner : outer, sb = b < 0.0 ? inner : outer;
  return 0.8862269 * (sb * erf1(b / sb) - sa * erf1(a / sa)) / d;
}

float veilMiddle(float a, float b, float inner, float outer) {
  float d = b - a;
  float sa = a < 0.0 ? inner : outer, sb = b < 0.0 ? inner : outer;
  float all = 0.8862269 * (sb * erf1(b / sb) - sa * erf1(a / sa));
  // How far from x = 0 the light lies, summed up over the way.
  float far = 0.5 * (sa * sa * exp(-a * a / (sa * sa)) - sb * sb * exp(-b * b / (sb * sb)) + sb * sb - sa * sa);
  // Too short a way, or too little light on it, to tell: halfway.
  float sure = smoothstep(0.02, 0.1, abs(d) / min(inner, outer)) * smoothstep(1e-4, 2e-3, abs(all));
  return mix(0.5, clamp((far / (abs(all) > 1e-6 ? all : 1e-6) - a) / (abs(d) > 1e-6 ? d : 1e-6), 0.0, 1.0), sure);
}

#endif
