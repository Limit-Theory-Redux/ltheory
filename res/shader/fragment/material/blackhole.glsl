#include fragment
#include math
#include noise
#include planet_detail
#include space_fog
#include fog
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
const float kLight = 1.1;     // the disc's brightest gas, as a star's surface is drawn
const float kLife = 26.0;     // turns the gas winds up over before it is laid down anew (radians, inner edge)
const float kTint = 1.35;    // its light's differences and colour, raised to this power, as a telescope's filter does
const float kThick = 0.05;   // half the disc's thickness, horizon radii: as thick at its cool outer edge as at its
                             // hot inner one, so from the side the edge doesn't hide the light behind it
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

// How much of the ray between the heights `s0` and `s1` over the disc's plane, `len` long, lies in its gas, whose
// density falls off as a bell of half width `h`: 1 for the whole way straight through it.
float throughDisc(float s0, float s1, float len, float h) {
  float a = s0 / h, b = s1 / h;
  // The bell's integral (tanh is within 2 % of it); along the plane, its height here
  float share = abs(b - a) > 0.05 ? (tanh(1.17 * b) - tanh(1.17 * a)) / (b - a) * 0.5 : 0.564 * exp(-a * b);
  return abs(share) * len / h;
}

// The stars toward `d`, where the ray leaves for: `foot` is a pixel's size on the screen (radians), and theirs
// there, so the bend draws them out as it does the sky.
vec3 starsAt(vec3 d, float foot, uint salt) {
  vec3 q = d * 46.0, c = floor(q);
  vec3 h = cellHash(c, salt + 51u), g = cellHash(c, salt + 52u);
  vec3 at = normalize(c + 0.25 + 0.5 * h);
  float off = length(cross(d, at)) / max(1.1 * foot, 1e-5);
  float bright = g.x < 0.35 ? 0.25 + 3.0 * pow(g.y, 9.0) : 0.0;
  return mix(vec3(1.0, 0.78, 0.55), vec3(0.65, 0.8, 1.0), g.z) * bright * exp(-off * off);
}

void main() {
  float foot = length(fwidth(normalize(pos - eye)));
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
  int turned_ = 0;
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
    bool cross_ = s0 * s1 < 0.0;
    float thick = kThick;
    if (!cross_ && min(abs(s0), abs(s1)) > 2.2 * thick) continue;
    vec3 q = mix(prev, p, cross_ ? s0 / (s0 - s1) : 0.5);
    float rq = length(q);
    if (rq <= kInner || rq >= rOuter) continue;
    // Through its thickness in steps where the ray grazes it, in one where it cuts across
    float across = abs(dot(normalize(v), n)), graze = 1.0 - smoothstep(0.12, 0.3, across);
    float way = (graze > 0.0 ? graze * throughDisc(s0, s1, length(p - prev), thick) : 0.0)
      + (cross_ ? (1.0 - graze) / max(across, 0.12) : 0.0);
    if (way < 0.004) continue;
    // The light that went more than once round the hole comes as a ring thinner than a pixel: drawn below
    turned_ += cross_ ? 1 : 0;
    if (turned_ > 2) continue;
    float angle = atan(dot(q, t2), dot(q, t1));
    float gas = mix(discGas(rq, angle, u1 * kLife, lay1, salt), discGas(rq, angle, u0 * kLife, lay0, salt), w0);
    // Its heat: none at its inner edge, most a little outside it, then falling as r^-3/4
    float x = kInner / rq;
    float heat = pow(x, 0.75) * pow(max(1.0 - sqrt(x), 0.0), 0.25) / 0.488;
    float shift = sqrt(max(1.0 - 1.5 / rq, 0.0)) / (1.0 + sqrt(0.5 / (rq * rq * rq)) * dot(L, n));
    float T = max(kelvin * heat * pow(gas, 0.13) * mix(1.0, shift, kShift), 400.0);
    float edge = smoothstep(kInner, kInner * 1.06, rq) * smoothstep(rOuter, rOuter * 0.5, rq);
    // It thins out outward: seen flat its outer gas is a veil, and from the side the light behind shines through
    float o = 1.0 - exp(-(1.2 + 3.2 * disc) * gas * edge * way * min(1.0, 2.0 * x * x));
    vec3 glow = planck(T) / hottest.g * vec3(0.596, 1.0, 2.314);
    light += through * o * pow(glow, vec3(kTint)) * kLight * (0.5 + 0.5 * disc);
    through *= 1.0 - o;
    if (through < 0.01) break;
  }

  // The ring of light that went round the hole, at 2.6 radii (3 sqrt(3) / 2) off its middle: as wide as a pixel at
  // least, and as much dimmer
  float miss = sqrt(h2), wide = max(0.018, 0.8 * foot * length(ro));
  vec3 ringLight = pow(planck(kelvin * 0.9) / hottest.g * vec3(0.596, 1.0, 2.314), vec3(kTint));
  light += through * ringLight * kLight * disc * 0.9 * (0.018 / wide) * exp(-pow((miss - 2.61) / wide, 2.0));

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
    sky = mix(clear, spaceBackdropHaze(out_), haze) + starsAt(out_, foot, salt);
  }
  // The fog over it, up to the hole, and for the sky all the way
  vec4 clip = mProj * (mView * vec4(pos, 1.0));
  vec2 at = clip.xy / max(clip.w, 1e-30) * 0.5 + 0.5;
  vec4 front = fogAt(at, length(origin - eye)), all_ = fogAt(at, fogGridFar);
  light = light * front.a + front.rgb * (1.0 - through + (captured ? through : 0.0));
  sky = captured ? vec3(0.0) : sky * all_.a + all_.rgb;
  float behind = through * skyW;
  float a = max(1.0 - through + behind, 0.5 * min(max3(light.r, light.g, light.b), 1.0));
  if (a < 1e-3) discard;
  outColor = vec4((light + behind * sky) / a, a);
  FRAGMENT_CORRECT_DEPTH;
}
