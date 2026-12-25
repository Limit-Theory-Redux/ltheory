#include fragment
#include math
#include material_id
#include draw_block
#include fade

#define scale (drawScale.x)
#define strength (drawUser[0].x)  // how far the scan view has come over the rock, 0..1

/* The scan view of a rock (RockScanLayer): a scanner's projection laid over the lit rock, on its own mesh. The rock
   goes dark under it and shows as light: bright where it is seen edge on, with thin slices through it, and its veins
   as lines leading down into it (`asVeinLines`), as bright as what a laser takes for hitting the rock there.

   It is switched on by a scan plane that sweeps up the rock as the player sees it, leaving the projection behind;
   then the veins light up from the surface inward. Switched off, the same runs backward. While it is on, a
   faint band goes through the slices now and then.

   Drawn with alpha blending: its light over how much of the rock it hides. */
#group 1
layout(std140) uniform MaterialParams {
  vec4 surfA;       // the rock's own (material/asteroid_proc)
  vec4 veinXform;
  vec4 shell;       // rgb the scanner's colour, w how much of the rock's own light is taken away
  vec4 vein;        // rgb the veins' light, w how much of it is left where a laser takes little
  vec4 form;        // x the slices' light, y how many of them to the rock's radius, z the edge's light, w the body's
  vec4 scan;        // x how many spots, y the cosine a laser takes its all within
  vec4 scanSpots[24];
};
uniform sampler3D texVeins;   // AsteroidProcMesh.bakeVeins
uniform sampler3D texNoise;   // GroundNoise

#include asteroid_surface
#include asteroid_scan

const float kSweep = 0.6;     // the share of the switching on that the scan plane takes

void main() {
  fadeOut();
  vec3 n = normalize(vertNormal);
  vec3 view = normalize(transpose(mat3(mWorld)) * (eye - pos));
  float seconds = shaderTime;

  // The scan plane, up the rock as it is seen
  vec3 up = vec3(mView[0][1], mView[1][1], mView[2][1]);
  float height = dot(pos - mWorld[3].xyz, up) / scale;
  float swept = 1.0 - min(strength / kSweep, 1.0);
  float sweep = mix(1.25, -1.0, swept * swept);
  float behind = sweep - height;
  float cover = smoothstep(0.0, 0.1, behind);
  float sweeping = smoothstep(0.0, 0.04, strength) * (1.0 - smoothstep(0.9 * kSweep, kSweep, strength));
  float edge = sweeping * exp(-abs(behind) * 45.0);
  float after = sweeping * exp(-max(behind, 0.0) * 5.0) * step(0.0, behind);
  if (cover <= 0.0 && edge < 0.004) discard;

  // The body: thin light face on, a bright rim
  float faceOn = abs(dot(n, view));
  float rim = pow(1.0 - faceOn, 3.0);
  float light = form.w * (0.35 + 0.65 * (1.0 - faceOn)) + form.z * rim;

  // Slices through it, every fifth heavier; a band going up them slowly
  float slice = vertPos.y * form.y;
  float lines = 0.55 * scanLines(slice, 1.1) + scanLines(slice * 0.2, 1.7);
  float round_ = fract(seconds / 6.0) * 4.4 - 2.2;
  float band = exp(-pow2((vertPos.y - round_) / 0.16));
  light += form.x * lines * (0.45 + 0.55 * (1.0 - faceOn)) * (1.0 + 0.8 * band + 2.0 * after);
  light += 0.05 * band * form.w;

  // The veins, lit up once the plane has passed: from the ground inward, for a moment brighter than they stay
  float lit = clamp((strength - 0.4) / 0.6, 0.0, 1.0);
  vec3 ore = vec3(0.0);
  if (lit > 0.0) {
    uint salt = uint(max(surfA.y, 0.0) * 64.0) * 16u + 40u;
    float thick = max(ubo_viewport.w / 720.0, 1.0);
    vec2 veins = asVeinLines(vertPos, n, -view, veinXform, 1.1 * thick, 1.2 * lit, salt);
    vec3 dir = normalize(vertPos + vec3(0.0, 1e-5, 0.0));
    float share = asScanShare(dir, scanSpots, int(scan.x), scan.y);
    float gain = mix(vein.w, 1.0, share * share) * (1.0 + 1.2 * lit * (1.0 - lit));
    // The ground a laser does well on is tinted a little too, so it is found from farther off
    ore = vein.rgb * ((min(veins.x, 1.4) + 0.16 * veins.y) * gain + 0.045 * share * share * smoothstep(0.0, 0.5, lit));
  }

  float hide = shell.w * cover;
  vec3 c = shell.rgb * (light * cover + 1.1 * edge) + ore * cover;
  outColor = vec4(c / max(hide, 1e-3), hide);
}
