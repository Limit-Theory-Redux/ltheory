#include fragment
#include math
#include noise
#include draw_block

// A black hole, drawn on a shell `halo` of its horizon's radii round it (`StarLook`,
// `PlanetMaterials.star`): each ray from the eye is followed through its gravity (a Schwarzschild
// photon: its acceleration -3/2 h^2 r / |r|^5, the horizon's radius 1), so the sky behind it bends
// into a ring; a ray that falls in is black; a ray crossing its accretion disc takes the disc's light,
// hotter toward the inner edge, brighter on the side turning toward the eye, the disc's far side seen
// bent over the top and under the bottom. Where a ray leaves, the sky (the environment map) is drawn
// in its new direction, faded in only where it is bent enough to tell from the scene behind.
// Drawn with alpha blending (its colour over its coverage).

#define origin (mWorld[3].xyz)  // camera-relative position of the hole
#define rHole (drawScale.x)     // its horizon's radius
#define time (drawUser[0].x)

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;       // its disc's inner edge's colour (its black body's, linear)
  float halo;       // the shell's radius / the horizon's radius
  float seed;       // 0..1
  float spin;       // its disc's turns a second at its inner edge
  float tilt;       // 0..1 how far its disc leans
  float disc;       // 0..1 its disc's brightness and thickness
};

const int kSteps = 200;

void main() {
  // One layer of the shell (it faces inward): from outside its far side, from within all of it.
  if (!gl_FrontFacing) discard;
  bool outside = length(eye - origin) > rHole * halo;

  // In horizon radii, from its centre; the ray starts where it enters the shell (or at the eye).
  vec3 ro = (eye - origin) / rHole;
  vec3 rd = normalize(pos - eye);
  vec3 p = ro;
  if (outside) {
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
  float rInner = 3.0;
  float rOuter = halo * 0.75;

  vec3 light = vec3(0.0);
  float alpha = 0.0;
  bool captured = false;
  for (int i = 0; i < kSteps; ++i) {
    float r = length(p);
    if (r < 1.0) { captured = true; break; }
    if (r > halo * 1.001 && dot(p, v) > 0.0) break;
    float dt = clamp(0.06 * r, 0.015, 1.0);
    vec3 prev = p;
    v += -1.5 * h2 * p / pow(r, 5.0) * dt;
    p += v * dt;

    // Through the disc's plane: its light where the ray crosses it.
    float s0 = dot(prev, n);
    float s1 = dot(p, n);
    if (s0 * s1 < 0.0) {
      vec3 q = mix(prev, p, s0 / (s0 - s1));
      float rq = length(q);
      if (rq > rInner && rq < rOuter) {
        // Turning faster inward (r^-3/2), its gas streaked along its orbits.
        float angle = atan(dot(q, t2), dot(q, t1));
        float turn = time * spin * 6.2832 * pow(rInner / rq, 1.5);
        float swirl = smoothNoise(vec3(rq * 1.3, (angle - turn) * 2.5, seed * 10.0))
          * (0.6 + 0.4 * smoothNoise(vec3(rq * 4.0, (angle - turn) * 9.0, seed * 3.0)));
        // Hotter inward (r^-3/4): white-hot at the inner edge, orange-red outward.
        float heat = pow(rInner / rq, 0.75);
        vec3 col = mix(vec3(1.0, 0.32, 0.08), mix(color, vec3(1.0), 0.35), heat);
        // The side turning toward the eye brighter (Doppler beaming).
        float beta = 0.5 / sqrt(rq);
        float toward = dot(normalize(cross(n, q)), -normalize(v));
        float beam = pow(max(0.05, 1.0 + 1.6 * beta * toward), 3.0);
        float dens = disc * (0.35 + 0.65 * swirl)
          * smoothstep(rInner, rInner * 1.25, rq) * (1.0 - smoothstep(rOuter * 0.55, rOuter, rq));
        float a = clamp(dens * 0.95, 0.0, 1.0);
        light += (1.0 - alpha) * col * heat * beam * dens * 1.6;
        alpha += (1.0 - alpha) * a;
        if (alpha > 0.99) break;
      }
    }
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
    sky = textureLod(envMap, out_, 0.0).rgb;
  }
  vec3 c = light + (1.0 - alpha) * skyW * sky;
  float a = alpha + (1.0 - alpha) * skyW;
  if (a < 1e-3) discard;
  outColor = vec4(c / a, a);
  FRAGMENT_CORRECT_DEPTH;
}
