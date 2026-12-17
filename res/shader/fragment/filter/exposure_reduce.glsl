#version 330
#include exposure

/* The histogram's bands (filter/exposure_histogram) summed into one row, so
   the adapt pass reads each bin once: column b is bin b over the whole grid,
   laid out as the histogram's. */

#group 2
layout(std140) uniform Params {
    float bands;      // rows of the histogram
};
#group 3
uniform sampler2D histogram;

in vec2 uv;
out vec4 outColor;

void main() {
    int x = int(floor(gl_FragCoord.x));
    vec4 s = vec4(0.0);
    for (int r = 0; r < int(bands); r++) s += texelFetch(histogram, ivec2(x, r), 0);
    outColor = s;
}
