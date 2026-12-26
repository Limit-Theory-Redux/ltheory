#include fragment
#include math

/* How much of the light of each of a sky's stars reaches a place in its gas (include/sky_nebula): a volume of
   the box the banks lie in, a z slice per pass; a star a channel. */

#group 2
layout(std140) uniform Params {
    vec4 skyBank[4];
    vec4 skyFlat[4];
    vec4 skyStar[4];
    vec4 skyShine[4];
    vec4 skySeed;
    vec4 skyLook;
    vec4 volume;    // x texels per side, y the slice, z how far a star has cleared its hollow
};
#group 3
uniform sampler3D fogNoise; // gen/fog_noise

#define skyClear volume.z
#include sky_nebula

void main() {
  vec3 at = (vec3(floor(uv * volume.x), volume.y) + 0.5) / volume.x;
  outColor = skyLight((2.0 * at - 1.0) * SKY_BOX);
}
