#include fragment
#include math
#include noise
#include draw_block

// A star's corona: the faint, hot glow round its limb, its streamers fanning out unevenly, brighter on
// an active star. Drawn additively on a shell round the star, seen from outside or inside.

#define origin (mWorld[3].xyz)  // camera-relative position of the star
#define rStar (drawScale.x)     // the star's radius
#define time (drawUser[0].x)

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;       // its black body's colour (linear, brightest channel 1)
  float activity;   // 0..1: how bright and far its corona reaches
  float coronaScale; // the shell's radius / the star's radius
  float seed;
};

void main() {
  // One layer of the shell: its outside seen from outside, its inside from within (as the atmosphere).
  float rShell = rStar * coronaScale;
  bool outside = length(eye - origin) > rShell;
  if (gl_FrontFacing != outside || activity <= 0.0) discard;

  vec3 ro = eye - origin;
  vec3 rd = normalize(pos - eye);
  // The ray's closest approach to the star's centre, in its radii.
  float tc = -dot(ro, rd);
  vec3 closest = ro + rd * max(tc, 0.0);
  float d = length(closest) / rStar;
  // Behind the disc as seen from here: the star itself covers it.
  if (d < 1.0 && tc > 0.0) discard;

  // Round the limb: the angle about the line of sight, for the streamers.
  vec3 up = abs(rd.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
  vec3 a1 = normalize(cross(up, rd));
  vec3 a2 = cross(rd, a1);
  float angle = atan(dot(closest, a2), dot(closest, a1));
  float streamers = 0.55 + 0.45 * smoothNoise(vec3(angle * 3.0, seed * 31.7, time * 0.01))
    * smoothNoise(vec3(angle * 11.0, seed * 7.3, d * 2.0 - time * 0.02));

  float h = max(0.0, d - 1.0);
  float glow = (exp(-h * 9.0) * 0.6 + exp(-h * 2.2) * 0.25 * streamers) * activity;
  // Faded to nothing at the shell's edge.
  glow *= 1.0 - smoothstep(coronaScale * 0.7, coronaScale, d);
  if (glow < 1e-4) discard;

  // Whiter than its disc: the corona is millions of degrees hot.
  vec3 c = mix(color, vec3(1.0), 0.5) * glow * 2.0;
  outColor = vec4(c, 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
