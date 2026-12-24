#include fragment
#include math
#include lattice_noise
#include glow_capsule
#include draw_block

// A shot's impact, on a camera-facing quad (vertex/billboard/quad_draw): uv from -1 to 1 across
// it. A flash that dies fast, a shock front that runs out, tears and thins, and by kind sparks
// thrown every way, arcs, a splash or a fireball; driven by the impact's progress (0 when it lands,
// 1 when it is gone) and drawn additively.
//   drawUser[0]: rgb colour, w brightness
//   drawUser[1]: x the quad's half size (vertex shader), y kind (0 energy, 1 kinetic, 2 shield (a soft
//                glow; the bubble draws the rest),
//                3 ion, 4 blast), z progress, w seed

#define color (drawUser[0].xyz)
#define alpha (drawUser[0].w)
#define kind (drawUser[1].y)
#define progress (drawUser[1].z)
#define seed (drawUser[1].w)

// The fog in front of the burst (rgb the light it adds, a how much shows through).
flat in vec4 vFog;

bool isKind(float k) { return abs(kind - k) < 0.5; }

float cells(vec3 q, uint salt) { return valueNoise3(ivec3(int(seed * 8.0), 0, 0), q, salt); }

// What hot metal or gas shines like as it cools: white, yellow, orange, a last deep red (`heat` 1..0).
vec3 cooling(float heat) {
  return vec3(1.0, 0.16, 0.03) * smoothstep(0.0, 0.35, heat) * 1.6
       + vec3(0.6, 0.75, 0.10) * smoothstep(0.25, 0.7, heat)
       + vec3(0.3, 0.7, 1.35) * smoothstep(0.65, 1.0, heat);
}

// Sparks thrown out from the hit, one a sector of the circle at most: each has its own heading,
// speed and lean toward the eye (which shortens it), slows down and cools; its head leads a thin tail.
vec3 sparks(vec2 p, float r, float k, float sectors, float salt) {
  float turn = (atan(p.y, p.x) / TAU + 0.5) * sectors;
  float sector = floor(turn);
  ivec3 id = ivec3(int(sector), int(seed * 64.0), int(salt));
  float live = step(0.35, latticeValue(id, 51u));
  float lean = latticeValue(id, 53u);
  float speed = mix(0.45, 1.0, latticeValue(id, 57u)) * sqrt(1.0 - lean * lean * 0.85);
  // Its line, inside the sector.
  float heading = ((sector + mix(0.25, 0.75, latticeValue(id, 59u))) / sectors - 0.5) * TAU;
  vec2 way = vec2(cos(heading), sin(heading));
  float down = dot(p, way);
  float off = abs(dot(p, vec2(-way.y, way.x)));
  float head = speed * (1.0 - pow3(1.0 - k));
  float tail = head * mix(0.35, 0.8, k);
  float into = saturate((down - tail) / max(head - tail, 1e-4));
  float line = exp(-pow2(off * mix(220.0, 110.0, into))) * into * into * step(down, head + 0.006);
  float heat = saturate(1.15 - k * mix(1.0, 1.7, lean)) * (0.35 + 0.65 * into);
  return cooling(heat) * line * live * 2.6;
}

void main() {
  vec2 p = uv;
  float r = length(p);
  if (r >= 1.0) discard;
  float k = saturate(progress);
  float left = 1.0 - k;

  // The flash: brightest at once, gone in the first third.
  float flash = exp(-sqrt(40.0 * r / max(left, 0.05))) * pow3(left) * 3.0;
  // The shock front: a thin leading edge, light left behind it, torn as it spreads.
  float front = mix(0.08, 0.85, sqrt(k));
  float width = mix(0.05, 0.14, k);
  float torn = cells(vec3(p / max(r, 1e-3) * 3.0, k * 2.0), 61u);
  float d = (r - front * mix(1.0, 0.82 + 0.36 * torn, k)) / width;
  float ring = (d > 0.0 ? exp(-pow2(d * 1.8)) : 0.75 * exp(-pow2(d)) + 0.25 * exp(d * 0.6))
             * mix(1.0, 0.35 + 1.3 * torn, k) * pow(left, 1.6);
  vec3 c = glowHot(color, 0.8) * flash + color * ring * 0.6;

  if (isKind(0.0)) {
    // Energy: a splash of plasma that clings where it struck, breaking into cooling cells.
    float n = cells(vec3(p * 7.0, k * 3.0), 67u) * 0.65 + cells(vec3(p * 17.0, k * 5.0), 71u) * 0.35;
    float reach = mix(0.12, 0.5, sqrt(k));
    float splash = smoothstep(0.25 + 0.5 * k, 0.75 + 0.2 * k, n + 0.45 * (1.0 - r / reach)) * exp(-pow2(r / reach));
    c += mix(glowHot(color, 0.7), color, saturate(k * 2.5)) * splash * left * 1.6;
  }
  if (isKind(1.0) || isKind(4.0)) {
    c += sparks(p, r, k, 22.0, 0.0) + sparks(p, r, k, 13.0, 1.0);
  }
  if (isKind(2.0)) {
    // A shield: the bubble itself shows the hit (`ShieldSystem`); here only a soft, wide glow that
    // spreads over it.
    c += color * exp(-pow2(r * 2.2)) * left * left * 0.6;
  }
  if (isKind(3.0)) {
    // Ion: arcs that crawl over the struck surface from the hit, struck anew many times a second.
    float angle = atan(p.y, p.x);
    int strike = int(floor(k * 24.0));
    for (int i = 0; i < 4; i++) {
      float a = float(i) * 1.7 + seed + k * 3.0;
      float wob = valueNoise1(r * 9.0, strike * 4 + i, 73u) - 0.5
                + 0.5 * (valueNoise1(r * 23.0, strike * 4 + i, 79u) - 0.5);
      // How far across its line, as a length: the arc keeps its width from the hit out.
      float off = sin(angle - a - wob * 1.1) * r;
      float ahead = step(0.0, cos(angle - a - wob * 1.1));
      float reach = mix(0.35, 0.9, latticeValue(ivec3(strike, i, 0), 83u));
      float arc = (exp(-pow2(off * 90.0)) + 0.3 * exp(-pow2(off * 26.0))) * ahead * smoothstep(reach, reach * 0.4, r);
      c += glowHot(color, 0.8) * arc * left * 1.3;
    }
  }
  if (isKind(4.0)) {
    // A warhead's blast: a ball of fire whose skin boils and tears open as it cools from white through
    // orange to a dim glow.
    float reach = mix(0.18, 0.62, sqrt(k));
    float n = cells(vec3(p * 5.0 / (0.5 + k), k * 2.5), 89u) * 0.6 + cells(vec3(p * 13.0 / (0.5 + k), k * 5.0), 97u) * 0.4;
    float ball = saturate(1.0 - pow2(r / reach));
    float dense = smoothstep(0.12 + 0.55 * k, 0.65 + 0.35 * k, n * 0.7 + ball * 0.75);
    c += cooling(saturate(1.25 - k * 1.5) * (0.45 + 0.55 * dense)) * dense * sqrt(ball) * pow(left, 1.2) * 2.6;
  }

  c *= saturate((1.0 - r) * 3.0);
  outColor = vec4(c * (alpha * vFog.a), 0.0);
}
