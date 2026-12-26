#ifndef include_sky_lod
#define include_sky_lod

// The mip level of the sky's map (`envMap`, declared before this is included) that is as soft as `lod` is in a
// map of 2048 texels a side: a sky looks as soft in the haze and in reflections however finely it is held.
float skyLod(float lod) {
  return lod + max(log2(float(textureSize(envMap, 0).x) / 2048.0), 0.0);
}

#endif
