#version 330
/* -- Anti-aliasing on the finished image (FXAA) --------------------------------------------------------
   Smooths the stairs along an edge by where the edge runs, after FXAA 3.11 (Timothy Lottes, NVIDIA).
   - A pixel with little contrast to its four neighbours is left as it is, after five reads.
   - Along an edge, both of its ends are searched for: the nearer the end, the further the pixel is mixed with
     the one across the edge. So long flat stairs turn into slopes, and an outline keeps its shape.
   - Specks and thin lines are softened by how far they stand out of the eight pixels round them.
   - The image is linear light of any brightness, so contrast is measured on its square root, near what the eye
     sees, and against the brighter side: edges in the dark are smoothed as those in the light.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec2 size;
    float fxaaQualitySubpix;            // how far specks and thin lines are softened (0..1)
    float fxaaQualityEdgeThreshold;     // the least contrast smoothed, as a share of the brighter side
    float fxaaQualityEdgeThresholdMin;  // and at all
};
#group 3
uniform sampler2D src;

in vec2 uv;
out vec4 outColor;

// The steps (pixels) the search takes along an edge, each way.
const int kSteps = 6;
const float kStep[kSteps] = float[](1.0, 1.5, 2.0, 2.0, 4.0, 8.0);

float lumaOf(vec3 c) {
    return sqrt(max(dot(c, vec3(0.299, 0.587, 0.114)), 0.0));
}

float lumaAt(vec2 at) {
    return lumaOf(textureLod(src, at, 0.0).rgb);
}

// How far the edge at `at` runs along `way` (pixels, x), and how far the luma past its end lies off `middle` (y).
vec2 edgeEnd(vec2 at, vec2 way, float middle, float enough) {
    float along = 0.0, off = 0.0;
    for (int i = 0; i < kSteps; ++i) {
        along += kStep[i];
        off = lumaAt(at + way * along) - middle;
        if (abs(off) >= enough) break;
    }
    return vec2(along, off);
}

vec3 fxaa(vec2 pos, vec2 px) {
    vec3 color = textureLod(src, pos, 0.0).rgb;
    float M = lumaOf(color);
    float N = lumaAt(pos + vec2(0.0, -px.y)), S = lumaAt(pos + vec2(0.0, px.y));
    float W = lumaAt(pos + vec2(-px.x, 0.0)), E = lumaAt(pos + vec2(px.x, 0.0));
    float most = max(M, max(max(N, S), max(W, E)));
    float range = most - min(M, min(min(N, S), min(W, E)));
    if (range < max(fxaaQualityEdgeThresholdMin, most * fxaaQualityEdgeThreshold)) return color;

    float NW = lumaAt(pos + vec2(-px.x, -px.y)), NE = lumaAt(pos + vec2(px.x, -px.y));
    float SW = lumaAt(pos + vec2(-px.x, px.y)), SE = lumaAt(pos + vec2(px.x, px.y));

    float speck = clamp(abs((2.0 * (N + S + W + E) + NW + NE + SW + SE) / 12.0 - M) / range, 0.0, 1.0);
    speck = smoothstep(0.0, 1.0, speck);
    speck = speck * speck * fxaaQualitySubpix;

    // The edge's way, and the side across it that differs more.
    float level = abs(NW + SW - 2.0 * W) + 2.0 * abs(N + S - 2.0 * M) + abs(NE + SE - 2.0 * E);
    float upright = abs(NW + NE - 2.0 * N) + 2.0 * abs(W + E - 2.0 * M) + abs(SW + SE - 2.0 * S);
    bool isLevel = level >= upright;
    float before = isLevel ? N : W, after = isLevel ? S : E;
    bool isBefore = abs(before - M) >= abs(after - M);
    vec2 across = (isLevel ? vec2(0.0, px.y) : vec2(px.x, 0.0)) * (isBefore ? -1.0 : 1.0);
    vec2 along = isLevel ? vec2(px.x, 0.0) : vec2(0.0, px.y);
    // The search reads halfway between the two sides, where the sampler averages their light, not its root.
    float X = isBefore ? before : after;
    float middle = sqrt(0.5 * (M * M + X * X));
    float enough = 0.25 * max(abs(before - M), abs(after - M));

    vec2 back = edgeEnd(pos + 0.5 * across, -along, middle, enough);
    vec2 forth = edgeEnd(pos + 0.5 * across, along, middle, enough);
    vec2 end = back.x < forth.x ? back : forth;
    // Only the side of the edge that its nearer end cuts into is mixed.
    bool cuts = (end.y < 0.0) != (M < middle);
    float mixed = cuts ? 0.5 - end.x / (back.x + forth.x) : 0.0;
    return textureLod(src, pos + across * max(mixed, speck), 0.0).rgb;
}

void main() {
    outColor = vec4(fxaa(uv, 1.0 / size), 1.0);
}
