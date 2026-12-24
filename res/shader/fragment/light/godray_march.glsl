#include fragment
#include godrays

/* -- God rays, 1: the march ----------------------------------------------------
   Per texel (at the downsampled resolution), light gathered along the screen
   line toward the star, fading with distance along it. Each tap takes the light
   that shines toward the eye there and is not blocked: the scene (the star's
   disc, its corona, the haze lit round it, a ring's dust in front of it as
   drawn) where nothing nearer than the star stands, weighted by how close to
   the star it is seen. Anything in front (a planet, rocks, ships, stations)
   gives nothing, so its shadow streaks away from the star past its edges.
   48 taps, of which only those near enough to the star to count are taken,
   starting at a per-texel random offset (interleaved gradient noise)
   so the steps show as grain, not bands; the upsample (light/godray_apply)
   averages the grain over its 3x3 texels.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    float starDistance;   // eye to the star's centre, world units
    float starRadius;     // world units
    float glowPower;      // how tightly the source hugs the star (a power of the cosine to it)
    float sourceCap;      // the brightest a tap may be (one bright pixel can't flood the rays)
    float reach;          // share of the way to the star the march covers
    float decay;          // falloff per tap
};

#group 3
uniform sampler2D texScene;
uniform sampler2D texDepth;

const int TAPS = 48;

void main() {
    vec2 sunUV = godRaySunUV();
    vec2 delta = (sunUV - uv) * reach / float(TAPS);
    float j = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
    vec2 q = uv + delta * j;

    // The angle to the star from a screen offset (small angles): ndc / focal length
    vec2 focal = vec2(mProj[0][0], mProj[1][1]);
    float sinStar = clamp(starRadius / max(starDistance, 1.0), 1e-5, 1.0);
    float disc2 = 2.25 * sinStar * sinStar;   // 1.5 star radii, squared

    // A tap counts within `nearest` of the star, and each lies nearer than the one before:
    // the march starts at the first that does. All the taps' weights divide the sum.
    float nearest = sqrt(max(18.42 / glowPower, disc2));   // exp(-18.42 / 2) = 1e-4
    float whole = length(2.0 * (uv - sunUV) / focal);
    float first = floor((1.0 - nearest / max(whole, 1e-6)) * float(TAPS) / reach - j);
    int from = int(clamp(first, 0.0, float(TAPS)));
    float wsum = decay < 1.0 ? (1.0 - pow(decay, float(TAPS))) / (1.0 - decay) : float(TAPS);

    vec3 sum = vec3(0.0);
    float w = pow(decay, float(from));
    q += delta * float(from);
    for (int i = from; i < TAPS; i++) {
        vec2 qc = clamp(q, vec2(0.0), vec2(1.0));
        vec2 a = 2.0 * (qc - sunUV) / focal;
        float th2 = dot(a, a);
        // pow(cos th, p) ~ exp(-p th^2 / 2), plus everything on the disc
        float near = exp(-0.5 * glowPower * th2) + (th2 < disc2 ? 1.0 : 0.0);
        if (near > 1e-4) {
            float d = textureLod(texDepth, qc, 0.0).x;
            bool clear = d <= 0.0 || d >= 0.5 * farPlane || d > starDistance - 1.5 * starRadius;
            // A tap that isn't a number (NaN fails c == c) is skipped: every pixel's march runs toward
            // the star, so one bad pixel near it would otherwise reach almost the whole screen.
            vec3 raw = clear ? textureLod(texScene, qc, 0.0).xyz : vec3(0.0);
            vec3 c = clamp(raw, vec3(0.0), vec3(sourceCap));
            if (all(equal(raw, raw))) sum += w * near * c;
        }
        w *= decay;
        q += delta;
    }
    outColor = vec4(sum / wsum, 1.0);
}
