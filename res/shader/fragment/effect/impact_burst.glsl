#include fragment
#include math
#include noise
#include draw_block

// A shot's impact, on a camera-facing quad (vertex/billboard/quad_draw): uv from -1 to 1 across
// it. A flash that dies fast, a shock ring that runs out and thins, and sparks or arcs by kind,
// all driven by the impact's progress (0 when it lands, 1 when it is gone); drawn additively.
//   drawUser[0]: rgb colour, w brightness
//   drawUser[1]: x the quad's half size (vertex shader), y kind (0 energy, 1 kinetic, 2 shield,
//                3 ion, 4 blast), z progress, w seed

#define color (drawUser[0].xyz)
#define alpha (drawUser[0].w)
#define kind (drawUser[1].y)
#define progress (drawUser[1].z)
#define seed (drawUser[1].w)

bool isKind(float k) { return abs(kind - k) < 0.5; }

vec3 hot(vec3 c, float whiteness) {
  vec3 h = mix(c, vec3(1.0), whiteness);
  return h * (h / max(avg(h), 1e-3));
}

void main() {
  vec2 p = uv;
  float r = length(p);
  float angle = atan(p.y, p.x);
  float k = saturate(progress);

  // The flash: brightest at once, gone in the first third.
  float flash = exp(-sqrt(40.0 * r / max(1.0 - k, 0.05))) * pow(1.0 - k, 3.0) * 3.0;
  // The shock ring: runs out to the edge, thinning and fading.
  float ringR = mix(0.08, 0.85, sqrt(k));
  float ringW = mix(0.05, 0.16, k);
  float ring = exp(-pow2((r - ringR) / ringW)) * pow(1.0 - k, 1.6);
  vec3 c = hot(color, 0.8) * flash + color * ring * 0.9;

  if (isKind(1.0) || isKind(4.0)) {
    // Sparks: thin rays thrown out on random headings, their tips running ahead of the ring.
    float sector = floor((angle + PI) / TAU * 24.0);
    float heading = (sector + 0.5) / 24.0 * TAU - PI;
    float live = step(0.45, noise(sector + seed * 31.0));
    float reach = mix(0.3, 1.0, noise(sector * 1.7 + seed)) * sqrt(k) * 1.1;
    float off = abs(sin(angle - heading)) * r;
    float spark = exp(-pow2(off * 90.0)) * smoothstep(reach, reach - 0.25, r) * step(0.05, r);
    c += hot(color, 0.6) * spark * live * pow(1.0 - k, 1.2) * 2.0;
  }
  if (isKind(2.0)) {
    // A shield: a hexagonal shimmer over the flash, cooler and wider.
    vec2 h = p * 9.0;
    vec2 cell = abs(fract(vec2(h.x + 0.5 * floor(h.y), h.y)) - 0.5);
    float grid = smoothstep(0.42, 0.5, max(cell.x, cell.y));
    c += color * grid * exp(-pow2(r * 1.8)) * pow(1.0 - k, 2.0) * 0.8;
  }
  if (isKind(3.0)) {
    // Ion: arcs that crawl over the struck surface.
    for (int i = 0; i < 4; i++) {
      float fi = float(i);
      float a = fi * 1.7 + seed + k * 3.0;
      float wob = valueNoise(vec2(r * 6.0 + fi * 11.0, floor(k * 30.0) + seed)) - 0.5;
      float arc = exp(-pow2((sin(angle - a) + wob * 0.6) * r * 30.0)) * smoothstep(0.8, 0.1, r);
      c += hot(color, 0.8) * arc * (1.0 - k) * 0.9;
    }
  }
  if (isKind(4.0)) {
    // A warhead's blast: a fireball that cools from white through orange to a dim glow.
    float ball = exp(-pow2(r / mix(0.15, 0.55, sqrt(k))));
    float churn = 0.7 + 0.6 * valueNoise(vec3(p * 4.0, seed + k * 3.0));
    vec3 fire = mix(vec3(3.0, 2.6, 2.0), vec3(1.6, 0.45, 0.08), saturate(k * 2.0));
    c += fire * ball * churn * pow(1.0 - k, 1.4) * 1.6;
  }

  c *= saturate(1.0 - r);
  outColor = vec4(c * alpha, 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
