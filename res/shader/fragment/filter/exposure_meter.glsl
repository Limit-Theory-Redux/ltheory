#include common
#include exposure

/* The scene's luminance on the meter's grid (see include/exposure): each cell
   reads 4 x 4 taps spread over its share of the scene (each a bilinear tap, the
   mean of 2 x 2 pixels) and of the linear depth at them. Out: x the log2 mean
   luminance of the taps on a surface, y their share times the cell's weight,
   z and w the same for the taps on the backdrop (the sky, the stars, glows over
   them). As light/composite: a surface has a linear depth over 0 and under half
   the far plane; the backdrop has none or the far one. A cell's weight favours the middle of the
   view: centre-weighted metering. */

#group 2
layout(std140) uniform Params {
    vec2 grid;          // the meter's cells across and down
    float centreWeight; // a cell's extra weight at the middle of the view over one at its edge
};
#group 3
uniform sampler2D scene;
uniform sampler2D depth;

in vec2 uv;
out vec4 outColor;

void main() {
    vec2 cell = floor(gl_FragCoord.xy);
    ivec2 depthSize = textureSize(depth, 0);
    float surfSum = 0.0, surfCount = 0.0, skySum = 0.0;
    for (int j = 0; j < 4; j++) {
        for (int i = 0; i < 4; i++) {
            vec2 p = (cell + (vec2(i, j) + 0.5) / 4.0) / grid;
            vec3 c = texture(scene, p).rgb;
            // A NaN or inf texel must not poison the whole histogram
            float l = clamp(dot(c, vec3(0.2126, 0.7152, 0.0722)), 0.0, 65504.0);
            if (!(l == l)) l = 0.0;
            ivec2 dp = clamp(ivec2(p * vec2(depthSize)), ivec2(0), depthSize - 1);
            float z = texelFetch(depth, dp, 0).x;
            if (z > 0.0 && z < 0.5 * farPlane) {
                surfSum += l;
                surfCount += 1.0;
            } else {
                skySum += l;
            }
        }
    }
    float skyCount = 16.0 - surfCount;
    // Elliptical distance from the middle: 0 there, 1 at the middle of an edge
    vec2 d = (cell + 0.5) / grid * 2.0 - 1.0;
    float weight = 1.0 + centreWeight * (1.0 - smoothstep(0.0, 1.0, length(d)));
    float tiny = exp2(kExposureLogMin - 1.0);
    outColor = vec4(
        log2(max(surfSum / max(surfCount, 1.0), tiny)), weight * surfCount / 16.0,
        log2(max(skySum / max(skyCount, 1.0), tiny)), weight * skyCount / 16.0);
}
