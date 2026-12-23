#include fragment
#include planet_detail

/* -- The ground's noise volume, one slice ------------------------------------------
   include/planet_ground's gradient noise (`gradNoiseDAt`), baked once into a tiling volume
   (Modules/CelestialObjects/GroundNoise): `size`^3 texels over `cells` lattice cells a side, its corners wrapped at the
   volume's edge so it repeats without a seam. A texel holds the noise at its centre:
   x the value, yzw its gradient (per cell), as `gradNoiseDAt` gives them.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
  int slice;  // z of the slice
  int size;   // texels a side
  int cells;  // lattice cells a side
  uint salt;
};

vec3 wrappedGradient(vec3 c, uint s) {
  float m = float(cells);
  return cellHash(mod(c, m), s) * 2.0 - 1.0;
}

void main() {
  vec3 q = (vec3(gl_FragCoord.xy, float(slice) + 0.5)) * float(cells) / float(size);
  vec3 i = floor(q), f = q - i;
  vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  vec3 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
  vec3 g000 = wrappedGradient(i, salt);
  vec3 g100 = wrappedGradient(i + vec3(1.0, 0.0, 0.0), salt);
  vec3 g010 = wrappedGradient(i + vec3(0.0, 1.0, 0.0), salt);
  vec3 g110 = wrappedGradient(i + vec3(1.0, 1.0, 0.0), salt);
  vec3 g001 = wrappedGradient(i + vec3(0.0, 0.0, 1.0), salt);
  vec3 g101 = wrappedGradient(i + vec3(1.0, 0.0, 1.0), salt);
  vec3 g011 = wrappedGradient(i + vec3(0.0, 1.0, 1.0), salt);
  vec3 g111 = wrappedGradient(i + vec3(1.0, 1.0, 1.0), salt);
  float n000 = dot(g000, f);
  float n100 = dot(g100, f - vec3(1.0, 0.0, 0.0));
  float n010 = dot(g010, f - vec3(0.0, 1.0, 0.0));
  float n110 = dot(g110, f - vec3(1.0, 1.0, 0.0));
  float n001 = dot(g001, f - vec3(0.0, 0.0, 1.0));
  float n101 = dot(g101, f - vec3(1.0, 0.0, 1.0));
  float n011 = dot(g011, f - vec3(0.0, 1.0, 1.0));
  float n111 = dot(g111, f - vec3(1.0, 1.0, 1.0));
  float a0 = mix(n000, n100, u.x), a1 = mix(n010, n110, u.x);
  float b0 = mix(n001, n101, u.x), b1 = mix(n011, n111, u.x);
  float a = mix(a0, a1, u.y), b = mix(b0, b1, u.y);
  vec3 g = mix(mix(mix(g000, g100, u.x), mix(g010, g110, u.x), u.y),
               mix(mix(g001, g101, u.x), mix(g011, g111, u.x), u.y), u.z);
  float dx = mix(mix(n100 - n000, n110 - n010, u.y), mix(n101 - n001, n111 - n011, u.y), u.z);
  float dy = mix(a1 - a0, b1 - b0, u.z);
  outColor = vec4(mix(a, b, u.z), g + du * vec3(dx, dy, b - a)) * 1.6;
}
