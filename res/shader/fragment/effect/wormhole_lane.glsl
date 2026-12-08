#include fragment
#include deferred
#include gamma

// The throat's frame in the world, set at the top of `main`: the origin's sky is the game's own skybox
// (its nebula, `envMap`, the system the ship left) seen through the throat's lensing, with the made-up
// stars over it that streak as the ship closes in.
vec3 laneX;
vec3 laneY;
vec3 laneZ;
float laneRoll;
vec3 laneToWorld(vec3 s) {
  vec2 r = mat2(cos(-laneRoll), -sin(-laneRoll), sin(-laneRoll), cos(-laneRoll)) * s.xy;
  return laneX * r.x + laneY * r.y + laneZ * s.z;
}
#define WORMHOLE_ORIGIN_SKY(d, seed) (linear(texture(envMap, laneToWorld(d)).rgb) + wsStars(d, seed))
#include wormhole_sky

/* The lane's sky (`Modules/Travel/Managers/LaneScene`, over `vertex/farplane`): the wormhole's throat
   (include/wormhole_sky) drawn behind everything in the direction the lane runs, so the player's ship
   flies at it under its travel drive. Unlit, in HDR: the scene's bloom and tone mapping take it from
   here, so its rim and the destination's star glow as the scene's lights do. */

// The lane's values ride in the draw block's free slots (`drawUser`), the block a pass's `alloc`
// binds in group 2.
#include draw_block
#define laneTime  (drawUser[0])  // x: seconds since the jump; y: progress 0..1; z: the entry 0..1; w: the exit 0..1
#define laneAxis  (drawUser[1])  // xyz: the way to the throat (world, unit)
#define laneUp    (drawUser[2])  // xyz: up across it (world)
#define laneSkies (drawUser[3])  // x: the origin sky's seed; y: the destination's; z: brightness
#define laneStar  (drawUser[4])  // rgb: the destination star's colour; a: its brightness

void main() {
  vec3 V = normalize(vertPos);
  vec3 z = normalize(laneAxis.xyz);
  vec3 x = normalize(cross(laneUp.xyz, z));
  vec3 y = cross(z, x);
  // A slow roll round the axis.
  float roll = laneTime.x * 0.05;
  laneX = x;
  laneY = y;
  laneZ = z;
  laneRoll = roll;
  vec3 d = vec3(dot(V, x), dot(V, y), dot(V, z));
  d.xy = mat2(cos(roll), -sin(roll), sin(roll), cos(roll)) * d.xy;

  float t = laneTime.x;
  float progress = laneTime.y;
  float open = smoothstep(0.0, 1.0, laneTime.z);
  float leave = laneTime.w;
  float throat = (0.045 + 0.30 * pow(progress, 1.7)) * open + leave * leave * 3.2;
  // The stars only start to stream once the throat has opened: from still, as the drive engages.
  float streak = (0.15 + 0.65 * progress) * smoothstep(0.2, 1.0, laneTime.z) + 0.6 * leave;
  float jitter = wsHash31(vec3(gl_FragCoord.xy, fract(t * 7.0) * 61.0));
  vec3 c = wormholeSky(d, throat, t, streak, laneSkies.xy, laneStar, jitter) * laneSkies.z;
  // The flash as the throat tears open.
  c += vec3(0.7, 0.85, 1.3) * exp(-t * 5.0) * 6.0 * exp(-acos(clamp(d.z, -1.0, 1.0)) * 2.0);

  gl_FragDepth = 1.0;
  setAlbedo(c);
  setAlpha(1.0);
  setDepth();
  setNormal(-V);
  setRoughness(0);
  setMaterial(Material_NoShade);
}
