#include fragment

// The last pass of the light-transport nebula (Nebula2): brings it to the
// level every nebula is drawn at.

#group 2
layout(std140) uniform Params {
    vec4 genLook;   // face data written by TexGen.Cube (must stay the first three members)
    vec4 genUp;
    vec4 genSize;   // x = face size in pixels
    float meanBrightness;
    float maxBrightness;
};
#group 3
uniform samplerCube gas;    // the raw light-transport nebula
uniform sampler2D statsTex; // precomputed 1x1 (mean, stddev) from gen/nebula_stats

#include texcube
#include nebula_grade

void main() {
  vec4 c = texture(gas, cubeMapDir(uv));
  vec2 stats = texture(statsTex, vec2(0.5)).xy;
  outColor = vec4(nebulaGrade(c.xyz, stats, meanBrightness, maxBrightness), c.w);
}
