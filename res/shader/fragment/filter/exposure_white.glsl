#include common
#include exposure

/* How much of the ground in each of the meter's cells is white (see include/exposure), less how much of it is
   black: the mean, over the 4 x 4 taps the meter reads (filter/exposure_meter), of what the surfaces' G-buffer says
   of it (`setGroundWhite`, include/deferred). Drawn before the lighting takes the G-buffer over. */

#group 2
layout(std140) uniform Params {
    vec2 grid; // the meter's cells across and down
};
#group 3
uniform sampler2D normalMat;

in vec2 uv;
out vec4 outColor;

const float kNoShade = 0.375; // include/deferred: Material_NoShade

void main() {
    vec2 cell = floor(gl_FragCoord.xy);
    ivec2 size = textureSize(normalMat, 0);
    float white = 0.0;
    for (int j = 0; j < 4; j++) {
        for (int i = 0; i < 4; i++) {
            vec2 p = (cell + (vec2(i, j) + 0.5) / 4.0) / grid;
            vec4 g = texelFetch(normalMat, clamp(ivec2(p * vec2(size)), ivec2(0), size - 1), 0);
            if (g.w == kNoShade) white += g.z > 3.0 ? max(3.0 - g.z, -1.0) : clamp(g.z - 2.0, 0.0, 1.0);
        }
    }
    outColor = vec4(white / 16.0);
}
