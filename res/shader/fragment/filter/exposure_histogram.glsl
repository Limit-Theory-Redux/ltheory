#version 330
#include exposure

/* The meter's grid (filter/exposure_meter) as a histogram of log2 luminance
   (see include/exposure): column b, row r holds bin b among the grid rows of
   band r: x the weight of everything in view, y of the surfaces alone, z and w
   the same weights times the cells' log2 luminance (the bin's mean is z / x).
   Column kExposureBins holds the band's totals of x and y, and in z that of the white ground's weight. */

#group 2
layout(std140) uniform Params {
    vec2 grid;        // the meter's cells across and down
    float rowsPerBand;
    float whiteOn;    // 1: `white` holds this frame's
};
#group 3
uniform sampler2D meter;
uniform sampler2D white; // filter/exposure_white's grid

in vec2 uv;
out vec4 outColor;

void main() {
    ivec2 at = ivec2(floor(gl_FragCoord.xy));
    float bin = float(at.x);
    bool totals = at.x >= kExposureBins;
    int y0 = int(float(at.y) * rowsPerBand);
    int y1 = min(int(float(at.y + 1) * rowsPerBand), int(grid.y));
    int w = int(grid.x);
    float total = 0.0, surf = 0.0, totalLog = 0.0, surfLog = 0.0;
    for (int y = y0; y < y1; y++) {
        for (int x = 0; x < w; x++) {
            vec4 m = texelFetch(meter, ivec2(x, y), 0);
            if (totals) {
                total += m.y + m.w;
                surf += m.y;
                // (its share is of the whole cell, the meter's weight with it)
                if (whiteOn > 0.5) totalLog += (m.y + m.w) * texelFetch(white, ivec2(x, y), 0).x;
            } else {
                if (exposureBinOf(m.x) == bin) {
                    float l = clamp(m.x, kExposureLogMin, kExposureLogMax);
                    total += m.y; surf += m.y;
                    totalLog += m.y * l; surfLog += m.y * l;
                }
                if (exposureBinOf(m.z) == bin) {
                    total += m.w;
                    totalLog += m.w * clamp(m.z, kExposureLogMin, kExposureLogMax);
                }
            }
        }
    }
    outColor = vec4(total, surf, totalLog, surfLog);
}
