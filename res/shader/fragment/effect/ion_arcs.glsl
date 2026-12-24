#include fragment
#include math
#include lattice_noise
#include glow_capsule
#include draw_block

// The arcs an ion bolt leaves on what it strikes, on a camera-facing quad (vertex/billboard/quad_draw):
// uv from -1 to 1 across it. Its charge runs off along the hull in arcs from where it struck, each
// struck anew many times a second, shorter and dimmer as the charge drains. Drawn additively.
//   drawUser[0]: rgb colour, w brightness
//   drawUser[1]: x the quad's half size (vertex shader), z progress (0 when it lands, 1 when it is
//                gone), w seed

#define color (drawUser[0].xyz)
#define alpha (drawUser[0].w)
#define progress (drawUser[1].z)
#define seed (drawUser[1].w)

// The fog in front of the arcs (rgb the light it adds, a how much shows through).
flat in vec4 vFog;

const int ARCS = 5;

void main() {
  float r = length(uv);
  float pixel = fwidth(r);
  if (r >= 1.0) discard;
  float left = 1.0 - saturate(progress);
  float angle = atan(uv.y, uv.x);
  int strike = int(floor(progress * 26.0));

  vec3 c = vec3(0.0);
  for (int i = 0; i < ARCS; i++) {
    int own = strike * 8 + i;
    float reach = mix(0.3, 0.95, latticeValue(ivec3(own, int(seed), 0), 83u)) * sqrt(left);
    if (r > reach) continue;
    float heading = float(i) * (TAU / float(ARCS)) + seed + 1.3 * latticeValue(ivec3(own, int(seed), 1), 89u);
    float bend = valueNoise1(r * 7.0, own, 73u) - 0.5 + 0.55 * (valueNoise1(r * 19.0, own, 79u) - 0.5)
               + 0.3 * (valueNoise1(r * 47.0, own, 97u) - 0.5);
    // How far across its line, as a length: the arc keeps its width all the way out.
    float turned = angle - heading - bend * 1.2;
    if (cos(turned) <= 0.0) continue;
    float off = sin(turned) * r;
    float core = max(0.006, pixel);
    float arc = exp(-pow2(off / core)) * (0.006 / core) + 0.22 * exp(-pow2(off * 24.0));
    c += glowHot(color, 0.8) * arc * smoothstep(reach, reach * 0.35, r);
  }
  outColor = vec4(c * (left * 1.6 * alpha * vFog.a), 0.0);
}
