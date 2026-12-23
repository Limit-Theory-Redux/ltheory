#ifndef include_dust_cloud
#define include_dust_cloud

/* -- The dust clouds, at a point ----------------------------------------------------
   The clouds DustCloudVolumes has baked (gen/dust_cloud, gen/dust_cloud_light), and
   the light they send toward the eye, for the passes that hold them: light/fog_fill
   (per froxel) and light/fog_detail (per pixel, with the detail finer than the bake).

   Lit as real dust: nothing glows. A grain sends on `dustGrain` of the light that
   meets it, mostly onward (Henyey-Greenstein, g 0.6), and blue light is stopped more
   than red (`dustStops`). So a cloud's light is its grains' share of the star's light
   that got that far, a quarter of it against a white surface facing the star with
   the phase's mean at 1: bright only toward the star, dim and brown from its side,
   dark against what lies behind it where it is thick. Light scattered again reaches
   deeper and comes from all round; each further order is dimmer, less forward and
   less stopped than the one before, and there is only as much of it as there is dust
   round the point (fitted to photons followed through such clouds).

   The includer declares, before including it: dustCount and the dust arrays below,
   and the samplers fogNoise (`noiseAt`: include/nebula), dustDensity, dustLight.

     vec4 dustPos[4]    camera-relative middle of the cloud's box, w its unit (world units)
     vec4 dustX[4]      its axes, w half its box along each, in its unit
     vec4 dustY[4]
     vec4 dustZ[4]
     vec4 dustSun[4]    toward the star from the cloud, w its slab in the volumes
     vec4 dustSeed[4]   where in the noise it lies, w how far the shear draws it out
     vec4 dustLook[4]   x its extinction per unit of its density and length at the haze's
                        default strength, y where its box's middle lies along z
----------------------------------------------------------------------------- */

const float DUST_SLABS = 4.0;                         // clouds in the volumes
const vec3 DUST_CELLS = vec3(240.0, 80.0, 160.0);     // texels of a cloud's density
const vec3 DUST_LIGHT_CELLS = vec3(72.0, 32.0, 56.0); // and of its light
const float DUST_CELL = 0.3788;                       // gen/dust_cloud's DUST_BIG

const vec3 dustGrain = vec3(0.62, 0.60, 0.57);   // the share of the light a grain sends on
const vec3 dustStops = vec3(0.75, 1.0, 1.32);    // extinction in red, green and blue

float dustPhase(float c, float g) {
  return (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5);
}

// Cloud k's extinction per unit of its density and of its length: it thins out and thickens with
// the haze's strength, as all the dust.
float dustDepth(int k) { return dustLook[k].x * spaceHaze; }

// `span` widened by where the ray from o along d (in a box's own unit and axes, `unit` world units
// long) is inside the box of half size h; as it is where the ray misses the box.
vec2 withBox(vec2 span, vec3 o, vec3 d, vec3 h, float unit) {
  // An axis the ray runs across: never parallel to a side
  d = mix(d, vec3(1e-6), lessThan(abs(d), vec3(1e-6)));
  vec3 a = (-h - o) / d, b = (h - o) / d;
  vec3 lo = min(a, b), hi = max(a, b);
  float enter = max(lo.x, max(lo.y, lo.z)), leave = min(hi.x, min(hi.y, hi.z));
  if (leave <= max(enter, 0.0)) return span;
  return vec2(min(span.x, enter * unit), max(span.y, leave * unit));
}

// Camera-relative p in cloud k's box, in the cloud's unit from the box's middle.
vec3 dustLocal(int k, vec3 p) {
  vec3 d = p - dustPos[k].xyz;
  return vec3(dot(d, dustX[k].xyz), dot(d, dustY[k].xyz), dot(d, dustZ[k].xyz)) / dustPos[k].w;
}

// Cloud k's baked density at u (dustLocal) for a sample `across` wide.
float dustBaked(int k, vec3 u, float across) {
  vec3 h = vec3(dustX[k].w, dustY[k].w, dustZ[k].w);
  vec3 w = u / h * 0.5 + 0.5;
  if (any(lessThan(w, vec3(0.0))) || any(greaterThan(w, vec3(1.0)))) return 0.0;
  float lod = clamp(log2(max(across * DUST_CELLS.x / (2.0 * h.x), 1.0)), 0.0, 3.0);
  // Never across the slab's end: the next one may hold no cloud yet, and what its texels are is undefined
  float edge = 0.5 * exp2(ceil(lod)) / DUST_CELLS.z;
  w.z = (dustSun[k].w + clamp(w.z, edge, 1.0 - edge)) / DUST_SLABS;
  return textureLod(dustDensity, w, lod).r;
}

// What the octaves finer than the bake make of the density at u, about a mean of 1: each as
// strong as those above it, and each fading out as its cell nears the sample's width.
float dustFine(int k, vec3 u, float across) {
  float cell = DUST_CELL * 1.5 / 8.87;
  if (across >= cell) return 1.0;
  vec3 q = vec3(u.x / dustSeed[k].w, u.y, u.z + dustLook[k].y) + dustSeed[k].xyz;
  vec4 big = noiseAt(q / (DUST_CELL * 2.4), 0.0);
  vec3 warp = vec3(big.a, big.r, 1.0 - big.a) - 0.48;
  float g = 0.0, f = 8.87;
  for (int i = 3; i < 6; i++) {
    float m = across * f / (DUST_CELL * 1.5);
    float keep = 1.0 - smoothstep(0.35, 1.0, m);
    if (keep <= 0.0) break;
    vec4 t = noiseAt(q / (DUST_CELL * 1.5) * f + warp * (0.6 * f) + vec3(1.7, 2.3, 0.9) * float(i), m);
    // From the field's own mean; the mean of e^n for a spread s is e^(s^2 / 2)
    float n = keep * ((i & 1) == 1 ? t.a - 0.512 : t.r - 0.499) * (i == 3 ? 5.81 : 4.90);
    float s = keep * (i == 3 ? 0.61 : 0.52);
    g += n - 0.5 * s * s;
    f *= 2.07;
  }
  return exp(g);
}

// The dust between u and the star (x), and round it (y), as sums of density.
vec2 dustShade(int k, vec3 u) {
  vec3 h = vec3(dustX[k].w, dustY[k].w, dustZ[k].w);
  vec3 half_ = 0.5 / DUST_LIGHT_CELLS;
  vec3 w = clamp(u / h * 0.5 + 0.5, half_, 1.0 - half_);
  w.z = (dustSun[k].w + w.z) / DUST_SLABS;
  return textureLod(dustLight, w, 0.0).rg;
}

/* The light of cloud k's dust at u per unit of its extinction, seen along V: `sun` is the star's
   light on a white surface there (0 in a shadow), `sky` the light of the sky all round. `iso`
   the same as if it went alike in every direction. */
vec3 dustGlow(int k, vec3 u, float dens, vec3 V, vec3 sun, vec3 sky, out vec3 iso) {
  float depth = dustDepth(k);
  vec2 shade = dustShade(k, u);
  // The near side of a wisp against its lee, finer than the light's grid holds it
  const float probe = 0.0318;
  vec3 L = dustSun[k].xyz;
  L = vec3(dot(L, dustX[k].xyz), dot(L, dustY[k].xyz), dot(L, dustZ[k].xyz));
  float tau = depth * (shade.x + max(dustBaked(k, u + L * probe, 0.0) - 0.5 * dens, 0.0) * probe);
  float around = depth * shade.y;
  float more = 0.31 * (1.0 - exp(-1.2 * around));
  float c = dot(V, dustSun[k].xyz);
  vec3 lit = vec3(0.0), even = vec3(0.0);
  float a = 1.0, b = 1.0, g = 0.6;
  for (int i = 0; i < 4; i++) {
    vec3 through = (i == 0 ? 1.0 : more) * a * exp(-dustStops * (tau * b));
    lit += through * min(dustPhase(c, g), 6.0);
    even += through;
    a *= 0.6;
    b *= 0.45;
    g *= 0.6;
  }
  vec3 dim = sky * exp(-dustStops * (0.8 * around));
  iso = dustGrain * (0.25 * sun * even + dim);
  return dustGrain * (0.25 * sun * lit + dim);
}

#endif
