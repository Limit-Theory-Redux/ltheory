#include fragment
#include fog
#include math
#include dither
#include space_fog
#include draw_block
#include thermal_glow
#include vacuum_blast

// A blast in vacuum (include/vacuum_blast), marched through its cloud on the billboard of
// vertex/billboard/vacuum_blast. Premultiplied alpha: the light the cloud gives and how much of
// what lies behind it hides.

#group 3
uniform sampler3D noiseVolume; // gen/fog_noise: r smooth, g ridged, b billows, a a second smooth one

const int MAX_STEPS = 44;

// The noise volume at `q` (in its cells), at mip `lod`.
vec4 volume(vec3 q, float lod) { return textureLod(noiseVolume, q * 0.125, max(lod, 0.0)); }

struct Gas {
  float density; // over the cloud's mean at its middle
  float heat;    // over the cloud's temperature now
  float out_;    // how far out it is among the gas that flies its way (0 middle, 1 the fastest)
};

// The gas at `q`, a point of the blast's own space `r` from the middle on the way `dir`; `lod` the
// volume's mip a march's step long at one cell a reach, `close` how far its finest threads show, `tear`
// how far it has come apart.
Gas gasAt(vec3 q, float r, vec3 dir, float lod, float close, float tear) {
  Gas gas;
  vec3 place = vec3(fract(seed * 0.173), fract(seed * 0.417), fract(seed * 0.931)) * 8.0;

  // No two ways out are alike: a hull tears where it is weakest. A jet's gas goes its way, the
  // faster the nearer to it.
  vec4 ways = volume(dir * 0.9 + place, 0.0);
  float speed = clamp(0.92 + 2.6 * (ways.r - 0.51), 0.5, 1.0);
  float along = dot(dir, seedTurn(throwWay));
  float cone = throwShare >= SPLASH ? smoothstep(-0.05, 0.12, along) * (1.0 - smoothstep(0.35, 0.8, along))
                                    : smoothstep(0.35, 0.97, along);
  speed *= mix(1.0, 0.16 + 0.84 * cone, min(throwShare, 1.0));

  // Lumps drawn out into fingers along the way they fly (`stretch`: the middle flies no way), finer
  // ones inside them.
  vec3 stretch = q / (r + 0.30);
  vec4 broad = volume(stretch * 1.1 + q * 1.9 + place.yzx, lod + 1.2);
  vec4 fine = detail > 0.5 ? volume(stretch * 2.7 + q * 5.0 + place.zxy, lod + 2.6) : vec4(0.51, 0.54, 0.48, 0.51);
  float knots = 1.7 * (broad.r - 0.51) + 1.3 * (broad.b - 0.48) + 1.1 * (fine.b - 0.48) + 0.8 * (fine.g - 0.54);
  // Threads in them, near enough to be seen, where there is gas to speak of.
  if (close > 0.0 && knots > -0.45) {
    vec4 threads = volume(stretch * 6.1 + q * 11.0 + place.xzy, lod + 3.1);
    knots += close * (1.3 * (threads.g - 0.54) + 0.8 * (threads.b - 0.48));
  }
  // Each finger's tip is as far out as its gas is thick.
  speed *= 1.0 + fingers * clamp(1.5 * knots, -0.5, 0.35);

  gas.out_ = r / (FASTEST * speed);
  // Slow and thick inside, fast and thin outside.
  float o2 = gas.out_ * gas.out_;
  float spread = exp(-3.2 * o2) * (1.0 - smoothstep(0.82, 1.0, gas.out_));
  // The gas between the fingers is thin; the middle is less torn than what flew out of it.
  float torn = mix(0.35, 1.0, smoothstep(0.05, 0.6, gas.out_)) * mix(0.6, 1.3, fingers);
  // Each lump flies on at its own speed: they draw apart into ever thinner sheets and threads.
  float contrast = torn * mix(4.5, 7.5, tear);
  gas.density = spread * exp(contrast * knots - 0.035 * (contrast * contrast - 20.0 * torn * torn));
  // Hot along the folds between its lumps, where it was squeezed; the fast gas outside has given most
  // of its heat to its speed.
  gas.heat = clamp(1.0 + 1.9 * (broad.g - 0.54) + 0.9 * (fine.g - 0.54) + 0.35 * knots - 0.40 * o2, 0.35, 1.5);
  return gas;
}

void main() {
  vec3 ro = eye;
  vec3 rd = normalize(pos - eye);
  float share = blastShare();
  float reach = blastReach();
  float thin = blastThinning();
  float bound = blastEdge();

  // The part of the ray inside the gas that can still be seen, in reaches.
  float toReach = 1.0 / (size * reach);
  vec3 oc = (ro - origin) * toReach;
  float b = dot(oc, rd);
  float h = b * b - dot(oc, oc) + bound * bound;
  if (h <= 0.0) discard;
  h = sqrt(h);
  float near = max(0.0, -b - h);
  float far = h - b;
  if (far <= near) discard;

  int count = steps > 0.5 ? min(int(steps), MAX_STEPS) : MAX_STEPS;
  float stride = (far - near) / float(count);
  // No finer than its march can follow, nor than a few pixels: a small blast is smooth, not grainy.
  float pixel = max(-b, 0.0) * 2.0 / (mProj[1][1] * ubo_viewport.w);
  float lod = log2(max(max(stride * 7.0, pixel * 56.0), 1e-3));
  float close = detail * (1.0 - smoothstep(0.003, 0.008, pixel));
  float tear = smoothstep(0.1, 0.6, share);
  vec3 wo = seedTurn(oc);
  vec3 wd = seedTurn(rd);
  vec3 sun = seedTurn(starDir);

  // As it spreads it cools: fast at first, the dust in it more slowly.
  float cooled = pow(FIRST_REACH / reach, 0.52);
  float heatNow = firstHeat * cooled;
  float depthNow = firstOpacity * 90.0 * thin; // what a ray through the middle would meet, were it all opaque
  // The star's light a grain of dust sends to the eye (most of it onward), and the sky's: soot and metal,
  // which keep most of it, the blue above all.
  const vec3 SOOT = vec3(1.0, 0.82, 0.66);
  float ahead = dot(rd, starDir);
  vec3 starlight = ubo_starLight.xyz * SOOT * (0.13 + 0.42 * pow(saturate(0.5 + 0.5 * ahead), 6.0));
  vec3 skylight = spaceFogColor(rd) * SOOT * 0.2;
  // The first flash: the camera is blinded for a moment.
  float flash = 1.0 + 5.0 * exp(-share * 45.0);

  vec3 light = vec3(0.0);
  float through = 1.0;
  float depthSum = 0.0; // how far along the ray its gas lies, by how much of it is seen
  float s = near + stride * mix(0.2, 0.8, ditherAt(gl_FragCoord.xy));
  for (int i = 0; i < MAX_STEPS; i++) {
    if (i >= count || through < 0.02) break;
    float here = s;
    vec3 q = wo + wd * s;
    s += stride;
    float r = length(q);
    vec3 dir = q / max(r, 1e-4);
    Gas gas = gasAt(q, r, dir, lod, close, tear);
    if (gas.density < 0.002) continue;

    float kelvin = heatNow * gas.heat;
    // Opaque while its electrons are loose, clear once it has cooled; the dust freezes out later.
    float ionized = smoothstep(2300.0, 4600.0, kelvin);
    float frozen = dustShare * (1.0 - smoothstep(1200.0, 2000.0, kelvin));
    float opacity = ionized + 0.55 * frozen + 0.045;
    float depth = depthNow * gas.density * opacity * stride * (1.0 - smoothstep(0.8, 1.0, r / bound));
    if (depth < 1e-4) continue;

    vec3 shine = thermalGlow(kelvin) * 0.34;
    // The clearing gas shines in its own colour, each atom as its electron falls back.
    float clearing = smoothstep(1500.0, 2600.0, kelvin) * (1.0 - smoothstep(3400.0, 5200.0, kelvin));
    shine += gasColor * (gasGlow * clearing * 0.5);
    // Dust in the star's light, shaded by the cloud between them: what lies toward the star from here,
    // by how far out this is on that side.
    float dusty = 0.55 * frozen / opacity;
    if (dusty > 0.01) {
      float side = dot(q, sun);
      float cover = depthNow * 2.6 * frozen * exp(-2.2 * max(r * r - side * side, 0.0)) * saturate(0.7 - side);
      shine += dusty * (starlight * exp(-cover) + skylight);
    }
    float hidden = 1.0 - exp(-depth);
    light += shine * (through * hidden);
    depthSum += through * hidden * here;
    through *= 1.0 - hidden;
  }

  // Its last remains are too thin to see; the end of its life takes what is left.
  float left = 1.0 - smoothstep(0.72, 1.0, share);
  light *= flash * left * brightness;
  // Dimmed, it is thinner too: no dark puff over what it struck.
  float coverage = saturate((1.0 - through) / 0.98) * left * min(brightness, 1.0);
  if (max(light.r, max(light.g, light.b)) + coverage < 1e-4) discard;
  // Its place is its gas's, not its quad's: a hull before the gas hides it, however near the quad is.
  float where = (through < 1.0 ? depthSum / (1.0 - through) : 0.5 * (near + far)) / toReach;
  vec3 place = eye + rd * where;
  outColor = applyFogPremult(vec4(light, coverage), place);
  float view = -(mView * vec4(place, 1.0)).z;
  gl_FragDepth = sceneDepthAt(view);
}
