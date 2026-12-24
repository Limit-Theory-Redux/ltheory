#ifndef include_star_gas
#define include_star_gas

/* -- The gas round a star -------------------------------------------------------------
   What a special star has thrown off or is made from, as a volume baked once from its
   seed (gen/star_gas) and drawn by material/stargas, in the gas's own axes (y the
   star's axis) and unit (its reach):
   - GAS_REMNANT: a pulsar's: the threads of the star that exploded, filled with the
     smooth blue light of the particles its wind carries;
   - GAS_WIND: what a Wolf-Rayet star has blown off: clumps with their near faces lit
     and tails drawn out from them;
   - GAS_CLOUD: the dusty cloud a young star is falling together from, two hollows blown
     open along its axis;
   - GAS_RING: the ragged shell of dust round a magnetar.
   A texel holds the gas's own light (or, of a cloud, the share of the star's light that
   reaches it) in rgb and how much it takes from what is behind it in a, each as its
   square root over a fixed range.
------------------------------------------------------------------------------------- */

const float GAS_REMNANT = 1.0;
const float GAS_WIND = 2.0;
const float GAS_CLOUD = 3.0;
const float GAS_RING = 4.0;

const float GAS_LIGHT_MAX = 16.0;
const float GAS_DEPTH_MAX = 36.0;

// Half the volume's box, for the gas of `kind`.
vec3 gasBox(float kind) {
  return kind < 1.5 ? vec3(0.98, 1.36, 1.06) : (kind < 2.5 ? vec3(1.12) : (kind < 3.5 ? vec3(1.25) : vec3(1.10, 0.75, 1.10)));
}

vec4 packGas(vec3 light, float depth, float kind) {
  float most = kind == GAS_CLOUD ? 1.0 : GAS_LIGHT_MAX;
  return vec4(sqrt(clamp(light / most, 0.0, 1.0)), sqrt(clamp(depth / GAS_DEPTH_MAX, 0.0, 1.0)));
}

vec4 unpackGas(vec4 texel, float kind) {
  float most = kind == GAS_CLOUD ? 1.0 : GAS_LIGHT_MAX;
  return texel * texel * vec4(vec3(most), GAS_DEPTH_MAX);
}

// Where the ray from `o` along `d` runs inside the box of half size `b`: x in, y out (none: x > y).
vec2 inBox(vec3 o, vec3 d, vec3 b) {
  vec3 inv = 1.0 / (sign(d) * max(abs(d), vec3(1e-6)) + step(abs(d), vec3(0.0)) * 1e-6);
  vec3 a = (-b - o) * inv, c = (b - o) * inv;
  vec3 lo = min(a, c), hi = max(a, c);
  return vec2(max(max(lo.x, lo.y), max(lo.z, 0.0)), min(hi.x, min(hi.y, hi.z)));
}

#endif
