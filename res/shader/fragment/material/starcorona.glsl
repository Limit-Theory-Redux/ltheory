#include fragment
#include math
#include noise
#include draw_block

// The light round a star, drawn additively on a shell `halo` of its radii round it, seen from outside
// or inside (`StarLook`, `PlanetMaterials.star`):
// - its corona: the faint, hot glow round its limb, its streamers fanning out unevenly;
// - a pulsar's two beams, sweeping round its spin axis, flashing when one turns toward the eye;
// - flares: bursts that brighten its corona and beams (a magnetar's);
// - its wind's nebula: a clumpy shell of glowing gas (a Wolf-Rayet star's);
// - a dusty disc round it, lit by it (a protostar's).
// Each is found along the eye's ray analytically (its closest approach to the star, to a beam's line,
// its crossing of the disc's plane): no marching.

#define origin (mWorld[3].xyz)  // camera-relative position of the star
#define rStar (drawScale.x)     // the star's radius
#define time (drawUser[0].x)

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;       // its black body's colour (linear, brightest channel 1)
  float activity;   // 0..1: how bright and far its corona reaches
  float halo;       // the shell's radius / the star's radius
  float seed;       // 0..1
  float beams;      // 0..1 its beams' brightness
  float spin;       // its beams' turns a second
  float tilt;       // 0..1 how far its beams (or its disc) lean from its spin axis
  float flares;     // 0..1 how often and how bright it bursts
  float wind;       // 0..1 its wind's nebula
  float disc;       // 0..1 its dusty disc
};

// How far a ray (from `ro`, along `rd`) runs inside a sphere of radius `r` round the origin, ahead
// of its start.
float inFront(vec3 ro, vec3 rd, float r) {
  float b = dot(ro, rd);
  float hh = b * b - dot(ro, ro) + r * r;
  if (hh <= 0.0) return 0.0;
  float t1 = -b + sqrt(hh);
  return max(0.0, t1 - max(-b - sqrt(hh), 0.0));
}

// Soft clouds: octaves of value noise, each turned off the grid (no square blocks), warped.
const mat3 kTurn = mat3(0.00, 0.80, 0.60, -0.80, 0.36, -0.48, -0.60, -0.48, 0.64);
float cloud(vec3 q) {
  q += 0.6 * vec3(smoothNoise(q * 0.7 + 3.1), smoothNoise(q * 0.7 + 7.7), smoothNoise(q * 0.7 + 1.3));
  float a = 0.0, w = 0.5;
  for (int i = 0; i < 4; ++i) {
    a += w * smoothNoise(q);
    q = kTurn * q * 2.03;
    w *= 0.5;
  }
  return a / 0.9375;
}

void main() {
  // One layer of the shell (it faces inward): from outside its far side, from within all of it.
  if (!gl_FrontFacing) discard;

  // In the star's radii, from its centre.
  vec3 ro = (eye - origin) / rStar;
  vec3 rd = normalize(pos - eye);
  float tc = -dot(ro, rd);
  vec3 closest = ro + rd * max(tc, 0.0);
  float d = length(closest);
  // Where the ray meets the star, if it does: what lies behind it is hidden.
  float b = dot(ro, rd);
  float h = b * b - dot(ro, ro) + 1.0;
  float tHit = h > 0.0 && -b - sqrt(h) > 0.0 ? -b - sqrt(h) : 1e9;
  bool hitsStar = tHit < 1e8;

  // Flares: now and then a burst, sharp and short.
  float flare = 0.0;
  if (flares > 0.0) {
    float burst = max(0.0, sin(time * 0.23 + seed * 40.0) * sin(time * 0.61 + seed * 13.0));
    flare = flares * pow(burst, 6.0) * 4.0;
  }

  vec3 c = vec3(0.0);

  // The corona, round the limb.
  if (activity > 0.0 && !hitsStar) {
    vec3 up = abs(rd.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
    vec3 a1 = normalize(cross(up, rd));
    vec3 a2 = cross(rd, a1);
    float angle = atan(dot(closest, a2), dot(closest, a1));
    float streamers = 0.55 + 0.45 * smoothNoise(vec3(angle * 3.0, seed * 31.7, time * 0.01))
      * smoothNoise(vec3(angle * 11.0, seed * 7.3, d * 2.0 - time * 0.02));
    float hgt = max(0.0, d - 1.0);
    float glow = (exp(-hgt * 9.0) * 0.6 + exp(-hgt * 2.2) * 0.25 * streamers) * activity * (1.0 + flare);
    glow *= 1.0 - smoothstep(min(halo, 4.0) * 0.7, min(halo, 4.0), d);
    // Whiter than its disc: the corona is millions of degrees hot.
    c += mix(color, vec3(1.0), 0.5) * glow * 2.0;
  }

  // Its spin axis, leaning by its seed, and two axes across it.
  vec3 axis = normalize(vec3(0.35 * sin(seed * 6.2832), 1.0, 0.35 * cos(seed * 6.2832)));
  vec3 e1 = normalize(cross(axis, vec3(0.0, 0.0, 1.0)));
  vec3 e2 = cross(axis, e1);

  // Two beams along one line through it, sweeping round its spin axis, from a glowing core (the star
  // itself a speck).
  if (beams > 0.0) {
    if (!hitsStar) c += mix(color, vec3(0.6, 0.75, 1.0), 0.5) * beams * 0.6 * exp(-max(0.0, d - 1.0) / 6.0);
    float phi = time * spin * 6.2832 + seed * 20.0;
    float th = tilt * 1.2;
    vec3 bdir = cos(th) * axis + sin(th) * (cos(phi) * e1 + sin(phi) * e2);
    // The closest approach of the eye's ray and the beam's line.
    float bb = dot(rd, bdir);
    float den = max(1e-5, 1.0 - bb * bb);
    float t = (bb * dot(bdir, ro) - dot(rd, ro)) / den;
    float s = (dot(bdir, ro) - bb * dot(rd, ro)) / den;
    if (t > 0.0 && t < tHit) {
      float dist = length(ro + rd * t - bdir * s);
      float sa = abs(s);
      float width = 1.5 + sa * 0.04;
      float along = exp(-sa / (halo * 0.35)) * (1.0 - smoothstep(halo * 0.6, halo * 0.95, sa));
      float core = exp(-dist * dist / (width * width));
      // Looking down a beam: through more of it, brighter (the lighthouse's flash).
      float depth = min(8.0, inversesqrt(den));
      c += mix(color, vec3(0.6, 0.75, 1.0), 0.5) * beams * core * along * depth * (1.5 + flare);
    }
  }

  // Its wind's nebula: a shell of gas at half the halo's radius, its light the path through it in front
  // of the eye (from outside or from within), clumped where the ray crosses it.
  if (wind > 0.0) {
    float R = halo * 0.5;
    float thick = halo * 0.22;
    float path = (inFront(ro, rd, R + thick * 0.5) - inFront(ro, rd, R - thick * 0.5)) / (thick * 2.0);
    float clump = 0.0;
    vec3 neb = vec3(0.0);
    float hh = b * b - dot(ro, ro) + R * R;
    if (hh > 0.0) {
      // Both crossings of its middle, the near one and the far one, where they lie ahead.
      for (int k = 0; k < 2; ++k) {
        float t = -b + (k == 0 ? -1.0 : 1.0) * sqrt(hh);
        if (t <= 0.0 || t > tHit) continue;
        vec3 q = (ro + rd * t) / R;
        float lump = smoothstep(0.3, 0.75, cloud(q * 2.5 + seed * 17.0));
        clump += lump;
        // Glowing hydrogen (red) and oxygen (blue-green), in patches.
        neb += lump * mix(vec3(1.0, 0.18, 0.3), vec3(0.2, 0.8, 1.0), smoothstep(0.35, 0.65,
          cloud(q * 1.2 + seed * 7.0)));
      }
    }
    c += neb * wind * path * 1.4;
    // And a faint haze inside it, round the star.
    c += mix(color, vec3(1.0, 0.3, 0.4), 0.5) * wind * 0.04 * exp(-d / (R * 0.4));
  }

  // Its dusty disc, in the plane across its spin axis (leaning by `tilt`), lit by the star.
  if (disc > 0.0) {
    vec3 n = normalize(axis + tilt * 0.5 * e1);
    float dn = dot(rd, n);
    if (abs(dn) > 1e-4) {
      float t = -dot(ro, n) / dn;
      if (t > 0.0 && t < tHit) {
        float r = length(ro + rd * t);
        float rInner = 1.8;
        float rOuter = halo * 0.9;
        if (r > rInner && r < rOuter) {
          // Rings and gaps, where planets are forming.
          float ring = 0.6 + 0.4 * sin(r * 1.7 + smoothNoise(vec3(r * 0.5, seed * 9.0, 0.0)) * 4.0);
          float gaps = smoothstep(0.2, 0.5, smoothNoise(vec3(r * 0.9, seed * 3.0, 1.0)));
          float lit = 1.0 / (0.3 + r * 0.25);
          float edges = smoothstep(rInner, rInner * 1.5, r) * (1.0 - smoothstep(rOuter * 0.6, rOuter, r));
          // Seen edge-on, through more dust.
          float view = min(4.0, 1.0 / max(0.15, abs(dn)));
          c += color * vec3(0.9, 0.6, 0.38) * disc * ring * gaps * lit * edges * view * 0.25;
        }
      }
    }
  }

  if (max(c.r, max(c.g, c.b)) < 1e-4) discard;
  outColor = vec4(c, 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
