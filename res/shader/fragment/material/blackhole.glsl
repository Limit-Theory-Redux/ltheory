#include fragment
#include math
#include noise
#include planet_detail
#include space_fog
#include star_surface
#include draw_block

// A black hole, drawn on a shell `halo` of its horizon's radii round it (`StarLook`, `PlanetMaterials.star`):
// each ray from the eye is followed through its gravity (a Schwarzschild photon: its acceleration
// -3/2 h^2 r / |r|^5, the horizon's radius 1), so the sky behind it bends into a ring; a ray that falls in is
// black; a ray crossing its thin disc takes the disc's light, by the gas's temperature there, the disc's far
// side seen bent over the top and under the bottom. The disc's gas is drawn out into fine arcs by the
// difference in the speed of its orbits. The light shifting as the gas turns toward the eye and away is held
// back to a tenth, so both of its sides show. One that is fed fast shoots two jets out along its axis, as a
// quasar does: thin, knotted, brighter where they come toward the eye. Where a ray leaves, the sky (the
// environment map) is drawn in its new direction, faded in only where it is bent enough to tell from the
// scene behind.
// Drawn with alpha blending (its colour over its coverage).

#define origin (mWorld[3].xyz)  // camera-relative position of the hole
#define rHole (drawScale.x)     // its horizon's radius
#define time (drawUser[0].x)

#group 1
layout(std140) uniform MaterialParams {
  float kelvin;     // its disc's hottest gas
  float halo;       // the shell's radius / the horizon's radius
  float seed;       // 0..1
  float spin;       // its disc's turns a second at its inner edge
  float tilt;       // 0..1 how far its disc leans
  float disc;       // 0..1 its disc's brightness and thickness
  float jets;       // 0..1 its jets' brightness, 0 none
};

const int kSteps = 220;
const float kInner = 3.0;     // the last orbit gas keeps, horizon radii
const float kLight = 1.7;     // the disc's brightest gas, as a star's surface is drawn
const float kLife = 26.0;     // turns the gas winds up over before it is laid down anew (radians, inner edge)
const float kShift = 0.12;    // how much of the light's shift from the gas's motion shows

// The disc's gas at the radius `r` and angle `a`, `age` (radians the inner edge has turned) after it was laid
// down: how much there is, about 1.
float discGas(float r, float a, float age, float lay, uint salt) {
  float b = a - age * pow(kInner / r, 1.5);
  vec2 e = vec2(cos(b), sin(b));
  float lr = log(r) * 5.0;
  float big = surfaceFbm(vec3(e * 1.7, lr + lay), 3, salt);
  float fine = surfaceFbm(vec3(e * 3.2, lr * 5.5 + lay), 5, salt + 5u);
  float thin = 1.0 - abs(gradNoise(vec3(e * 2.6, lr * 17.0 + 3.0 * big), salt + 9u));
  return exp(2.4 * big + 2.0 * fine - 0.25) * (0.62 + 0.55 * thin * thin * thin);
}

// The light a jet gives over a horizon radius of the ray at `p` (horizon radii), its axis `n`: gas thrown out near
// the speed of light, held in a narrow cone by its field, in knots that run outward.
float jetLight(vec3 p, vec3 n, uint salt) {
  float h = dot(p, n), along = abs(h);
  float wide = 0.35 + 0.055 * along;
  float off = length(p - n * h) / wide;
  if (off > 3.2 || along < 1.2) return 0.0;
  float side = h > 0.0 ? 0.0 : 37.0;
  float knots = gradNoise(vec3(along * 0.55 - time * 1.6, side, 1.0), salt + 41u)
    + 0.6 * gradNoise(vec3(along * 1.7 - time * 3.4, side, off * 0.8), salt + 42u);
  float ends = smoothstep(1.2, 3.0, along) * (1.0 - smoothstep(0.45, 0.92, along / halo));
  // A bright spine in a fainter sheath
  return (exp(-6.0 * off * off) + 0.22 * exp(-off * off)) * exp(1.9 * knots) * ends * 1.3
    / (wide * (1.0 + 0.05 * along));
}

void main() {
  // One layer of the shell (it faces inward): from outside its far side, from within all of it.
  if (!gl_FrontFacing) discard;

  // In horizon radii, from its centre; the ray starts where it enters the shell (or at the eye).
  vec3 ro = (eye - origin) / rHole;
  vec3 rd = normalize(pos - eye);
  vec3 p = ro;
  if (dot(ro, ro) > halo * halo) {
    float b = dot(ro, rd);
    float hh = b * b - dot(ro, ro) + halo * halo;
    if (hh < 0.0) discard;
    p = ro + rd * (-b - sqrt(hh));
  }
  vec3 v = rd;
  vec3 L = cross(p, v);
  float h2 = dot(L, L);

  // Its disc's plane, leaning by its seed and tilt, and two axes in it.
  vec3 n = normalize(vec3(tilt * sin(seed * 6.2832), 1.0, tilt * cos(seed * 6.2832)));
  vec3 t1 = normalize(cross(n, vec3(0.0, 0.0, 1.0)));
  vec3 t2 = cross(n, t1);
  float rOuter = halo * 0.55;
  uint salt = uint(seed * 65535.0);
  // Its gas, laid down twice, half a life apart, each faded in and out: it winds up only so far.
  float turned = time * spin * 6.2832 / kLife;
  float u0 = fract(turned), u1 = fract(turned + 0.5);
  float lay0 = floor(turned), lay1 = 31.0 + floor(turned + 0.5);
  float w0 = 1.0 - abs(2.0 * u0 - 1.0);
  vec3 hottest = planck(kelvin);

  vec3 light = vec3(0.0);
  float through = 1.0;
  bool captured = false;
  for (int i = 0; i < kSteps; ++i) {
    float r = length(p);
    if (r < 1.0) { captured = true; break; }
    if (r > halo * 1.001 && dot(p, v) > 0.0) break;
    // Short steps near the hole, where the ray turns, long ones out where it runs straight
    float dt = clamp(0.045 * r * smoothstep(0.9, 6.0, r) + 0.03 * r, 0.014, 2.0);
    vec3 prev = p, pull = -1.5 * h2 * p / pow(r, 5.0);
    p += v * dt + 0.5 * pull * dt * dt;
    v += 0.5 * (pull - 1.5 * h2 * p / pow(max(length(p), 0.5), 5.0)) * dt;

    if (jets > 0.0) {
      float toward = dot(-normalize(v), n) * sign(dot(p, n));
      light += through * jets * vec3(0.50, 0.72, 1.0) * jetLight(0.5 * (prev + p), n, salt) * dt * (1.0 + 0.7 * toward);
    }
    float s0 = dot(prev, n), s1 = dot(p, n);
    if (s0 * s1 >= 0.0) continue;
    vec3 q = mix(prev, p, s0 / (s0 - s1));
    float rq = length(q);
    if (rq <= kInner || rq >= rOuter) continue;
    float angle = atan(dot(q, t2), dot(q, t1));
    float gas = mix(discGas(rq, angle, u1 * kLife, lay1, salt), discGas(rq, angle, u0 * kLife, lay0, salt), w0);
    // Its heat: none at its inner edge, most a little outside it, then falling as r^-3/4
    float x = kInner / rq;
    float heat = pow(x, 0.75) * pow(max(1.0 - sqrt(x), 0.0), 0.25) / 0.488;
    float shift = sqrt(max(1.0 - 1.5 / rq, 0.0)) / (1.0 + sqrt(0.5 / (rq * rq * rq)) * dot(L, n));
    float T = max(kelvin * heat * pow(gas, 0.13) * mix(1.0, shift, kShift), 400.0);
    float edge = smoothstep(kInner, kInner * 1.06, rq) * smoothstep(rOuter, rOuter * 0.5, rq);
    float slant = max(abs(dot(normalize(v), n)), 0.12);
    float o = 1.0 - exp(-(1.2 + 3.2 * disc) * gas * edge / slant);
    light += through * o * planck(T) / hottest.g * vec3(0.596, 1.0, 2.314) * kLight * (0.5 + 0.5 * disc);
    through *= 1.0 - o;
    if (through < 0.01) break;
  }

  // Behind: black where the ray fell in, else the sky in its bent direction, where the bend shows.
  vec3 sky = vec3(0.0);
  float skyW = 1.0;
  if (!captured) {
    vec3 out_ = normalize(v);
    float bend = acos(clamp(dot(out_, rd), -1.0, 1.0));
    // Faded out toward the shell's edge, where the sky drawn behind takes over.
    vec3 near = ro - rd * dot(ro, rd);
    skyW = smoothstep(0.004, 0.05, bend) * (1.0 - smoothstep(0.35, 0.8, length(near) / halo));
    // ... under the haze that lies over the backdrop everywhere
    vec3 clear = linear(textureLod(envMap, out_, 0.0).rgb);
    float haze = spaceSkyHaze;
    sky = mix(clear, spaceBackdropHaze(out_), haze);
  }
  float behind = through * skyW;
  float a = max(1.0 - through + behind, 0.5 * min(max3(light.r, light.g, light.b), 1.0));
  if (a < 1e-3) discard;
  outColor = vec4((light + behind * sky) / a, a);
  FRAGMENT_CORRECT_DEPTH;
}
