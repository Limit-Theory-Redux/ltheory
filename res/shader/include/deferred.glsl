#include math

layout(location = 1) out vec4 outGBuffer1;
layout(location = 2) out vec4 outGBuffer2;

const float Material_SIZE       = 8.0;

const float Material_Diffuse = 0.0 / Material_SIZE;  // rock, ore: a dielectric
const float Material_Metal   = 1.0 / Material_SIZE;  // bare metal: a conductor, reflecting in its own colour
const float Material_Ice     = 2.0 / Material_SIZE;
const float Material_NoShade = 3.0 / Material_SIZE;  // lit by itself: its albedo is its light
const float Material_Paint   = 4.0 / Material_SIZE;  // paint over metal: a dielectric coat

// A lit material's lane of a per-material vec4 (Diffuse, Metal, Ice, Paint): its id is a multiple
// of 1 / Material_SIZE. NoShade takes no light, so has no lane.
float materialLane(vec4 lanes, float mat) {
  float i = mat * Material_SIZE;
  return i < 0.5 ? lanes.x : i < 1.5 ? lanes.y : i < 2.5 ? lanes.z : lanes.w;
}

// The albedo a white dielectric writes: 1, as the light passes count it (a hull's paint ends up the
// albedo its colour says, shiphull `PAINT_SCALE`; a rock's and its ice's are their colour). The
// metal materials' 3 x 2 pi output scale is no white: a metal reflects in its own albedo.
const float whiteAlbedo = 1.0;

// The colour a surface reflects light in (its specular colour, the light passes' `albedo` being what
// it scatters): a metal reflects in its own colour, paint, rock and ice reflect light as it comes.
vec3 specularColor(vec3 albedo, float mat) {
  return mat == Material_Metal ? albedo : vec3(whiteAlbedo);
}

vec2 encodeNormal(vec3 n) {
  return 0.5 * (vec2(atan(n.y, n.x) / PI, n.z) + 1.0);
}

vec3 decodeNormal(vec2 n) {
  vec2 ang = 2.0 * n - 1.0;
  vec2 scth = vec2(sin(ang.x * PI), cos(ang.x * PI));
  vec2 scphi = vec2(sqrt(1.0 - ang.y * ang.y), ang.y);
  return vec3(scth.y * scphi.x, scth.x * scphi.x, scphi.y);
}

void setAlbedo(vec3 a) {
  outColor.xyz = a;
}

void setAlpha(float alpha) {
  outColor.w = alpha;
}

void setDepth() {
  outGBuffer2.x = length(pos - eye);
}

void setNormal(vec3 n) {
  outGBuffer1.xy = encodeNormal(n);
}

void setRoughness(float roughness) {
  outGBuffer1.z = roughness;
}

void setMaterial(float m) {
  outGBuffer1.w = m;
}

// A planet's ground is lit by itself, so its roughness lights nothing: that lane says how white the ground is
// (snow, ice, salt), for the exposure (filter/exposure_white): from 2 (not at all) to 3 (white), over any roughness.
void setGroundWhite(float white) {
  outGBuffer1.z = 2.0 + white;
}
