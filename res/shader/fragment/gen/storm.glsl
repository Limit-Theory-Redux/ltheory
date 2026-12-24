#include fragment
#include gradient_noise

/* -- An ion storm's gas, one slice ---------------------------------------------------
   The gas of one storm (Modules/Rendering/Systems/StormVolumes, its shape from
   Modules/Weather/Managers/StormShape) in the box round it, `cells` texels, rendered a z
   slice per pass into its slab of the storms' volume. include/storm reads it.

   Lengths are in the storm's own unit, z along its axis. It follows what thin charged gas
   is seen to do:
   - it turns round its axis, faster near it, and rolls up into trailing arms, as a column
     of charge does by itself (the diocotron instability); a rope is two columns wound
     round each other, as parallel currents are;
   - where gas sweeps into gas it piles up in a front: sharp on the side it moves to,
     trailing off behind. Fronts at five sizes, the smaller ones on the larger;
   - most of it lies in dense lumps, round where they meet the thin gas and creased where
     they meet each other, the smaller ones on the larger, strewn along the arms;
   - between them the logarithm of its density varies as much at every size: broad faint
     stretches, few dense places;
   - its currents pinch into cords that run along the arms: where two smooth fields cross
     zero together, which is a curve;
   - the whole has no surface: it thins out.

   outColor: r the gas's density (1 is a dense place), g how strong a current's cord is
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec4 cells;    // xyz the box's texels, w the slice
    vec4 half_;    // xyz half the box, w 1 a rope, 0 a disc
    vec4 seed;     // xyz where in the noise it lies, w the thickness of a front's sharp side
    vec4 body;     // x its radius, y its height, z how far its arms trail, w its twist
    vec4 arms;     // x how many, y how much denser than between them, z how clear its middle, w its lean
    vec4 amount;   // x gas in fronts, y between them, z in cords, w in lumps
};

const float STORM_CORE = 0.14;   // as include/storm
const float STORM_PART = 0.30;   // as include/storm

// The gas unwound: straight out along its arms.
vec3 unwound(vec3 p) {
  float r = length(p.xy);
  float a = body.z * log(r + STORM_CORE) + body.w * p.z;
  float c = cos(a), s = sin(a);
  return vec3(c * p.x - s * p.y, s * p.x + c * p.y, p.z);
}

// The gas unwound part of the way: the arms draw its lumps out no more than a little.
vec3 partUnwound(vec3 p) {
  float a = STORM_PART * (body.z * log(length(p.xy) + STORM_CORE) + body.w * p.z);
  float c = cos(a), s = sin(a);
  return vec3(c * p.x - s * p.y, s * p.x + c * p.y, p.z);
}

// Round lumps, one about each cell of p: 1 in a lump's middle, less out to the crease between it and the next.
float lumpAt(vec3 p) {
  vec3 fl = floor(p), f = p - fl;
  ivec3 c = ivec3(fl);
  float nearest = 9.0;
  for (int z = -1; z <= 1; z++) {
    for (int y = -1; y <= 1; y++) {
      for (int x = -1; x <= 1; x++) {
        vec3 o = vec3(float(x), float(y), float(z));
        vec3 d = o + 0.5 + 0.5 * gradientAt(c + ivec3(x, y, z)) - f;
        nearest = min(nearest, dot(d, d));
      }
    }
  }
  return 1.0 - min(nearest * 1.15, 1.0);
}

float front(float a, float w) {
  return a > 0.0 ? exp(-a / w) : exp(a / (w * 7.0));
}

void main() {
  vec3 u = (vec3(floor(uv * cells.xy), cells.w) + 0.5) / cells.xyz * 2.0 - 1.0;   // -1..1 in the box
  vec3 p = u * half_.xyz;

  vec3 bend = gradientNoise3v(p * 1.3 + seed.xyz);
  vec3 fold = gradientNoise3v(p * 3.1 + seed.xyz * 1.7);
  vec3 b = p + bend * 0.20 + fold * 0.06;
  b.z -= arms.w * b.x * abs(b.x);

  // How much gas: the logarithm of it, from the body, its arms and its clear middle
  float r = length(b.xy);
  vec3 un = unwound(b);
  float arm = 0.5 + 0.5 * cos(arms.x * atan(un.y, un.x) + 1.8 * bend.z);
  arm = arm * arm * (3.0 - 2.0 * arm);
  // A disc is thickest at its axis
  float thickness = body.y * mix(0.55 + 0.75 * exp(-6.0 * r * r), 1.0, half_.w);
  float e = r * r / (body.x * body.x) + b.z * b.z / (thickness * thickness);
  float cover = 0.75 - 1.25 * e + arms.y * smoothstep(0.12, 0.45, r / body.x) * (arm - 0.55) - arms.z * exp(-e * 7.0);
  // Nothing left at the box's sides, thinning out round its axis so that no side shows
  float inside = smoothstep(1.0, 0.7, length(u.xy)) * smoothstep(1.0, 0.75, abs(u.z));
  if (inside <= 0.0 || cover < -6.0) {
    outColor = vec4(0.0);
    return;
  }

  vec3 q = un + seed.xyz * 2.3 + fold * 0.05;
  // The fronts: each size's lie on those of the size above
  float fronts = 0.0, f = 2.1, am = 1.0, carry = 1.0;
  vec3 at = q;
  for (int i = 0; i < 5; i++) {
    vec3 o = vec3(7.1, 3.3, -5.7) * float(i);
    float s = front(gradientNoise3(at * f + o), seed.w)
            * smoothstep(-0.35, 0.4, gradientNoise3(at * f * 0.5 + o + vec3(3.0, 57.0, 23.0)));
    fronts += am * s * carry;
    carry = mix(1.0, 0.3 + 1.4 * s, 0.6);
    am *= 0.68;
    f *= 2.03;
    at += fold * 0.04;
  }
  // Between them
  float g = 0.0;
  f = 2.2;
  am = 1.0;
  for (int i = 0; i < 4; i++) {
    g += am * gradientNoise3(at * f + vec3(5.0, 9.0 * float(i), 2.0));
    f *= 2.1;
    am *= 0.58;
  }
  // The lumps
  vec3 at3 = partUnwound(b + fold * 0.05) + seed.xyz * 3.1;
  float round_ = 0.58 * lumpAt(at3 * 2.0) + 0.28 * lumpAt(at3 * 4.6 + bend * 0.3 + vec3(3.0, 1.0, 7.0))
               + 0.14 * lumpAt(at3 * 10.0 + fold * 0.4 + vec3(11.0, 5.0, 2.0));
  float lump = 0.62 * cover + 0.55 * arms.y * smoothstep(0.12, 0.45, r / body.x) * (arm - 0.45) + 0.20 * g
             + 3.75 * (round_ - 0.60) - 0.37;
  float lumps = smoothstep(0.0, 0.45, lump) * (0.25 + 1.3 * clamp(lump, 0.0, 1.3));

  // The cords, each in a faint sheath
  float cords = 0.0;
  f = 1.9;
  am = 1.0;
  for (int i = 0; i < 3; i++) {
    vec3 o = vec3(-11.0 * float(i), 3.0, 8.0 * float(i));
    float n1 = gradientNoise3(q * f + o), n2 = gradientNoise3(q * f + o + vec3(31.0, 7.0, 13.0));
    float w = 0.03 * (1.0 + 0.25 * float(i));
    float d2 = (n1 * n1 + n2 * n2) / (w * w);
    cords += am * (1.0 / (1.0 + d2) + 0.10 / (1.0 + d2 * 0.04));
    am *= 0.55;
    f *= 1.9;
  }

  float gas = exp(cover * 1.25 + g * 1.1 - 0.35) * amount.y
            + exp(cover + g * 0.5) * amount.x * fronts * sqrt(fronts)
            + lumps * amount.w * (0.75 + 0.5 * min(fronts, 1.0));
  outColor = vec4(min(inside * gas, 30.0), inside * amount.z * cords * smoothstep(-1.6, 0.5, cover), 0.0, 1.0);
}
