#include fragment
#include fog_grid

/* -- The space fog, accumulated within groups of slices ------------------------------
   The first half of accumulating light/fog_fill's media from the eye: per froxel,
   the fog from the near boundary of its group of fogGridTilesX slices (a row of
   atlas tiles) to the far boundary of its own slice. light/fog_integrate then
   chains the groups, so no froxel reads more than a group's worth of slices.

   Each slice is integrated as a uniform medium over its depth (its light, dimmed
   by its own extinction as it goes). A storm's discharge lights the gas here, as it comes and
   goes too fast for the media, which are blended over the frames: gas gives its light by how
   much of it there is, which its extinction tells. Within the group:

   outColor: rgb the clouds' and storms' light (dimmed by all but the haze), a the
             transmittance of all but the haze
   outHaze:  r the haze's scattering of the star's light and g of the nebula's
             colour (scalars: light/fog_integrate lights them per view ray), both
             dimmed by everything; b the transmittance of everything
----------------------------------------------------------------------------- */

layout(location = 1) out vec4 outHaze;

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec4 grid;            // xy froxels across the screen
    vec4 strikePath[6];   // the discharge (include/strike)
    vec4 strikeLook;
    vec4 strikeTint;      // rgb its light on the gas, w the storm's extinction per unit of density
};

#group 3
uniform sampler2D texMedia; // light/fog_fill: outColor
uniform sampler2D texHaze;  // light/fog_fill: outHaze

#include storm_clear
#include strike

void main() {
  vec2 cells = grid.xy;
  vec2 texel = floor(uv * cells * vec2(float(fogGridTilesX), float(fogGridTilesY)));
  vec2 tile = floor(texel / cells);
  ivec2 local = ivec2(texel - tile * cells);
  int first = int(tile.y) * fogGridTilesX;
  int slice = first + int(tile.x);

  vec3 light = vec3(0.0);
  float T = 1.0, Tother = 1.0, glow = 0.0, ambient = 0.0;
  float tPrev = fogGridDistOf(float(first));
  bool struck = strikeLook.x >= 0.0;
  vec3 V = vec3(0.0);
  if (struck) {
    vec4 near = mProjInv * vec4((vec2(local) + 0.5) / cells * 2.0 - 1.0, -1.0, 1.0);
    V = normalize(mat3(mViewInv) * (near.xyz / near.w));
  }
  for (int i = 0; i < fogGridTilesX; i++) {
    int k = first + i;
    if (k > slice) break;
    ivec2 at = ivec2(i * int(cells.x), int(tile.y) * int(cells.y)) + local;
    vec4 m = texelFetch(texMedia, at, 0);
    vec3 h = texelFetch(texHaze, at, 0).xyz;
    float t = fogGridDistOf(float(k) + 1.0);
    float dt = t - tPrev;
    tPrev = t;
    float sigma = max(m.a, 0.0);
    float sigmaH = clamp(h.x, 0.0, sigma);
    float Tk = exp(-sigma * dt);
    float frac = sigma > 1e-9 ? (1.0 - Tk) / sigma : dt;
    vec3 lit = max(m.rgb, vec3(0.0));
    if (struck && sigma > sigmaH) {
      lit += strikeTint.rgb * (strikeAt(V * (t - 0.5 * dt), dt) * (sigma - sigmaH) / (STORM_CLEAR * strikeTint.w));
    }
    light += Tother * lit * frac;
    glow += T * max(h.y, 0.0) * frac;
    ambient += T * max(h.z, 0.0) * frac;
    T *= Tk;
    Tother *= exp(-(sigma - sigmaH) * dt);
  }
  outColor = vec4(light, Tother);
  outHaze = vec4(glow, ambient, T, 0.0);
}
