#include fragment
#include deferred
#include gamma

// The frame the origin's sky is seen in, set at the top of `main`: the origin's sky is the game's own
// skybox (its nebula, `envMap`, the system the ship left, kept to the end of the lane) seen through the
// throat's lensing, in the frame the lane had as it began (the lane turning later, at the arrival gate,
// does not turn it), with the made-up stars over it that streak as the ship closes in.
vec3 laneX;
vec3 laneY;
vec3 laneZ;
mat2 laneUnroll;  // turns the lane's slow roll back
vec3 laneToWorld(vec3 s) {
  vec2 r = laneUnroll * s.xy;
  return laneX * r.x + laneY * r.y + laneZ * s.z;
}
#define WORMHOLE_ORIGIN_SKY(d, seed) (linear(texture(envMap, laneToWorld(d)).rgb) + wsStars(d, seed))
#include wormhole_sky

/* The lane's sky (`Modules/Travel/Managers/LaneScene`, over `vertex/farplane`): the wormhole's throat
   (include/wormhole_sky) drawn behind everything in the direction the lane runs, so the player's ship
   flies at it under its travel drive. Unlit, in HDR: the scene's bloom and tone mapping take it from
   here, so its rim and the destination's star glow as the scene's lights do.
   Once the next system is built (`lanePortal`) it is a shell round the eye instead, at the depth it is
   given, that hides the scene behind it while the scene is drawn the first time; through the portal
   the throat is cut out of it: the scene shows through the throat and nowhere else. */

// The lane's values ride in the draw block's free slots (`drawUser`), the block a pass's `alloc`
// binds in group 2.
#include draw_block
#define laneTime  (drawUser[0])  // x: seconds since the jump; y: progress 0..1; z: the entry 0..1; w: the exit 0..1
#define laneAxis  (drawUser[1])  // xyz: the way to the throat (world, unit)
#define laneUp    (drawUser[2])  // xyz: up across it (world)
#define laneSkies (drawUser[3])  // x: the origin sky's seed; y: the destination's; z: brightness
#define laneStar  (drawUser[4])  // rgb: the destination star's colour; a: its brightness
#define laneEnv    (drawUser[6])  // xyz: the lane's axis as it began (world, unit)
#define laneEnvUp  vec3(drawUser[1].w, drawUser[2].w, drawUser[3].w) // up across the lane as it began
#define lanePortal (drawUser[5]) // x: 0 at the far plane, 0.5 a shell, 1 a shell with the throat cut out (the portal); y: the shell's distance (game units); z: seconds since the portal opened; w: the throat (radians) through the portal, the gate's ring as the eye sees it

void main() {
  vec3 V = normalize(vertPos);
  vec3 z = normalize(laneAxis.xyz);
  vec3 x = normalize(cross(laneUp.xyz, z));
  vec3 y = cross(z, x);
  // A slow roll round the axis.
  float roll = laneTime.x * 0.05;
  laneZ = normalize(laneEnv.xyz);
  laneX = normalize(cross(laneEnvUp, laneZ));
  laneY = cross(laneZ, laneX);
  float cr = cos(roll), sr = sin(roll);
  laneUnroll = mat2(cr, sr, -sr, cr);
  vec3 d = vec3(dot(V, x), dot(V, y), dot(V, z));
  d.xy = mat2(cr, -sr, sr, cr) * d.xy;

  float t = laneTime.x;
  float progress = laneTime.y;
  float open = smoothstep(0.0, 1.0, laneTime.z);
  float leave = laneTime.w;
  float throat = (0.045 + 0.30 * pow(progress, 1.7)) * open + leave * leave * 3.2;
  // Through the portal the throat is the arrival gate's ring, as wide as the eye sees it.
  bool shell = lanePortal.x > 0.25;
  bool portal = lanePortal.x > 0.75;
  if (portal) throat = lanePortal.w;
  // The stars only start to stream once the throat has opened: from still, as the drive engages.
  float streak = (0.15 + 0.65 * progress) * smoothstep(0.2, 1.0, laneTime.z) + 0.6 * leave;
  float jitter = wsHash31(vec3(gl_FragCoord.xy, fract(t * 7.0) * 61.0));
  // Through the portal the throat is a hole: the scene behind it (the new system, the arrival gate's
  // mouth filling the throat) shows through, and the sky is a shell round the eye that hides the
  // scene everywhere else.
  float theta = acos(clamp(d.z, -1.0, 1.0));
  if (portal && theta < throat * 0.96) discard;
  vec3 c = wormholeSky(d, throat, t, streak, laneSkies.xy, laneStar, jitter) * laneSkies.z;
  // The flash round the rim as the throat opens onto the new system.
  if (portal) {
    float rimAt = theta - throat;
    c += vec3(0.8, 0.9, 1.5) * exp(-lanePortal.z * 3.0) * 5.0 * exp(-max(rimAt, 0.0) / (throat * 0.6 + 0.02));
  }
  // The flash as the throat tears open.
  if (t < 3.0) c += vec3(0.7, 0.85, 1.3) * exp(-t * 5.0) * 6.0 * exp(-theta * 2.0);

  setAlbedo(c);
  setAlpha(1.0);
  if (shell) {
    // The shell at `lanePortal.y` along the view ray, in the scene's logarithmic depth: it hides what
    // lies behind it. The distance the fog and the haze read (the G-buffer's) stays the backdrop's: the
    // lane's gas and the haze over its sky go on as they were at the far plane.
    float D = lanePortal.y;
    vec4 clip = mProj * vec4((mView * vec4(V * D, 0.0)).xyz, 1.0);
    gl_FragDepth = log2(1.0 + clip.w) * (0.5 * Fcoef);
  } else {
    gl_FragDepth = 1.0;
  }
  setDepth();
  setNormal(-V);
  setRoughness(0);
  setMaterial(Material_NoShade);
}
