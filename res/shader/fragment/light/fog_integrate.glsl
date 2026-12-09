#include fragment
#include gamma
#include space_fog
#include fog_grid

/* -- The space fog, accumulated from the eye ----------------------------------------
   Per froxel of the atlas (include/fog_grid): the fog between the eye and the far
   boundary of its slice. light/fog_segment has it within each group of slices
   (a row of atlas tiles); here the groups in front are chained, and the haze is
   lit, once per view ray: its glow toward the star (spaceFogGlowLight) and the
   nebula's overall colour (spaceFogColor).

   A surface keeps at least 1 - spaceFogMax of itself through the haze (still a
   shape), so the transmittance holds the haze's share there; the clouds and
   storms beyond still dim it.

   outColor: rgb the light the fog adds in front of that boundary, a what shows
             through it
   outSky:   r how much of the nebula's colour the haze added (as a share of
             spaceFogColor), g the transmittance of everything but the haze: the
             backdrop is the nebula itself, which the haze does not hide
----------------------------------------------------------------------------- */

layout(location = 1) out vec4 outSky;

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;        // toward the star
    float pad0;
    vec3 lightColor;
    float pad1;
    vec4 grid;            // xy froxels across the screen
};

#group 3
uniform sampler2D texSegment;     // light/fog_segment: outColor
uniform sampler2D texSegmentHaze; // light/fog_segment: outHaze

void main() {
  vec2 cells = grid.xy;
  vec2 texel = floor(uv * cells * vec2(float(fogGridTilesX), float(fogGridTilesY)));
  vec2 tile = floor(texel / cells);
  ivec2 local = ivec2(texel - tile * cells);
  int group = int(tile.y);

  // The groups in front, then this froxel's own part of its group
  vec3 light = vec3(0.0);
  float T = 1.0, Tother = 1.0, glow = 0.0, ambient = 0.0;
  for (int g = 0; g <= fogGridTilesY; g++) {
    if (g > group) break;
    int col = g < group ? fogGridTilesX - 1 : int(tile.x);
    ivec2 at = ivec2(col * int(cells.x), g * int(cells.y)) + local;
    vec4 s = texelFetch(texSegment, at, 0);
    vec3 h = texelFetch(texSegmentHaze, at, 0).xyz;
    light += Tother * s.rgb;
    glow += T * h.x;
    ambient += T * h.y;
    T *= h.z;
    Tother *= s.a;
  }

  vec2 xy = (vec2(local) + 0.5) / cells;
  vec4 near = mProjInv * vec4(xy * 2.0 - 1.0, -1.0, 1.0);
  vec3 V = normalize(mat3(mViewInv) * (near.xyz / near.w));
  vec3 S = light + spaceFogGlowLight(V, lightDir, lightColor) * glow + spaceFogColor(V) * ambient;
  float hazeT = Tother > 1e-20 ? min(T / Tother, 1.0) : 1.0;
  outColor = vec4(S, Tother * max(hazeT, 1.0 - spaceFogMax));
  outSky = vec4(ambient, Tother, 0.0, 0.0);
}
