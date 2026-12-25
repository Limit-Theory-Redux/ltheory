// The noise each iteration of gen/nebula adds, one per column: the same for every pixel of a sky, so it is
// worked out here once, by the GPU itself (a CPU's sine would give other numbers, and another sky).

#include fragment
#include math
#include noise

#group 2
layout(std140) uniform Params {
    vec4 genLook;   // face data written by TexGen.Cube (must stay the first three members)
    vec4 genUp;
    vec4 genSize;
    float seed;
};

#include texcube

void main() {
  outColor = 0.02 * log(1.e-10 + noise4(floor(gl_FragCoord.x) + seed));
}
