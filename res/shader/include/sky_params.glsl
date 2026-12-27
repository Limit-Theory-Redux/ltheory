#ifndef include_sky_params
#define include_sky_params

/* What the shaders that make a sky's maps (gen/sky_gas, gen/sky_nebula) take: its gas and stars
   (include/sky_nebula), its colours and what lies behind it. */

#group 2
layout(std140) uniform Params {
    vec4 genLook;   // face data written by TexGen.Cube (must stay the first three members)
    vec4 genUp;
    vec4 genSize;   // x = face size in pixels
    vec4 skyBank[4];
    vec4 skyFlat[4];
    vec4 skyStar[4];
    vec4 skyShine[4];
    vec4 skySeed;
    vec4 skyLook;
    vec4 skyHot;    // rgb the gas's hue near a star, w how far a star has cleared its hollow
    vec4 skyBody;   // between; w how wide the band of far stars is
    vec4 skyEdge;   // where its light runs out; w how much dust lies in the band
    vec4 skyBand;   // xyz the axis of the band of far stars round the sky, w how bright it is
    vec4 skyBack;   // rgb the light behind it all, w how bright the whole sky is
    vec4 skySun;    // xyz the way to the system's own star, w how bright it is in the sky (0: drawn elsewhere)
    float onlyThrough; // 1: writes how much light comes through the gas from behind it, 0: the sky
    float skyFloor;    // the light that lies over the whole sky (its luminance), its darkest parts too
};
#define skyClear skyHot.w

// Dust takes blue light away most: how much of each colour comes through where `green` of the green light does.
vec3 skyThrough(float green) {
  return pow(vec3(max(green, 0.0)), vec3(0.75, 1.0, 1.3));
}

#endif
