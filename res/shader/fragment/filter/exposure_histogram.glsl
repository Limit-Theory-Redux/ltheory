#version 330
#include exposure

/* The meter's grid (filter/exposure_meter) as a histogram of log2 luminance
   (see include/exposure): column b, row r holds the weight of bin b among the
   grid rows of band r (x everything, the backdrop's share by `skyWeight`; y the
   surfaces alone). Column kExposureBins holds the band's totals: x the
   weight of every cell, y the weight on surfaces. */

#group 2
layout(std140) uniform Params {
    vec2 grid;        // the meter's cells across and down
    float rowsPerBand;
    float skyWeight;  // the weight of the backdrop's luminance against a surface's
};
#group 3
uniform sampler2D meter;

in vec2 uv;
out vec4 outColor;

void main() {
    ivec2 at = ivec2(floor(gl_FragCoord.xy));
    float bin = float(at.x);
    bool totals = at.x >= kExposureBins;
    int y0 = int(float(at.y) * rowsPerBand);
    int y1 = min(int(float(at.y + 1) * rowsPerBand), int(grid.y));
    int w = int(grid.x);
    float total = 0.0, surf = 0.0;
    for (int y = y0; y < y1; y++) {
        for (int x = 0; x < w; x++) {
            vec4 m = texelFetch(meter, ivec2(x, y), 0);
            if (totals) {
                total += m.y + m.w;
                surf += m.y;
            } else {
                if (exposureBinOf(m.x) == bin) { total += m.y; surf += m.y; }
                if (exposureBinOf(m.z) == bin) total += m.w * skyWeight;
            }
        }
    }
    outColor = vec4(total, surf, 0.0, 1.0);
}
