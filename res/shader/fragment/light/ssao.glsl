#include fragment
#include deferred
#include space_fog

/* -- Screen-space ambient occlusion --------------------------------------------
   How much of the sky each surface point sees past the geometry round it, for
   the ambient light (the nebula's, and planetshine): creases, hollows and
   contact points darken, so rocks and hulls look solid; open faces stay as
   they were. Direct starlight is not occluded here (its shadows come from the
   bodies, light/directional).

   At the downsampled resolution, for one full-res depth pixel per texel
   (fogDepthPixel, as the fog); the lighting passes upsample it by depth
   (include/ssao_upsample). 12 taps in the hemisphere round the normal, a
   cosine-weighted spiral turned per texel by interleaved gradient noise, each
   projected to the screen and compared with the depth there; an occluder
   farther than the radius from the tap counts less, so a ship in front of a
   distant rock does not darken the rock.
   out.r: the share of the sky seen (1 = open).
----------------------------------------------------------------------------- */

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    float radius;      // world units round the point that occlude it
    float strength;    // 0 none .. 1 full
    float maxDistance; // beyond this from the eye, no occlusion (it would be sub-pixel)
    float bias;        // world units: a tap this close behind the surface still counts as open
    float radiusPerDistance; // the radius is at most this share of the point's distance
};

#group 3
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;

const int TAPS = 12;

void main() {
    ivec2 size = textureSize(texDepth, 0);
    ivec2 px = fogDepthPixel(uv, size);
    float depth = texelFetch(texDepth, px, 0).x;
    vec4 nm = texelFetch(texNormalMat, px, 0);
    if (depth <= 0.0 || depth >= min(maxDistance, 0.5 * farPlane) || nm.w == Material_NoShade) {
        outColor = vec4(1.0);
        return;
    }
    vec3 V = normalize(worldDir);
    vec3 p = V * depth;
    // The neighbourhood scales with the distance (and so with what fills the
    // screen): a ship a hundredth of a unit across, close by, samples round
    // its own hull, not three units of the rock behind it.
    float r = min(radius, depth * radiusPerDistance);
    float biasHere = min(bias, 0.02 * r);
    vec3 N = decodeNormal(nm.xy);
    if (dot(N, V) > 0.0) N = -N;   // a normal seen from behind (thin parts)

    // A tangent frame round N, turned by a per-texel angle
    float j = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
    vec3 t0 = normalize(abs(N.y) < 0.99 ? cross(N, vec3(0.0, 1.0, 0.0)) : cross(N, vec3(1.0, 0.0, 0.0)));
    vec3 b0 = cross(N, t0);
    float rot = j * 6.2831853;
    vec3 T = cos(rot) * t0 + sin(rot) * b0;
    vec3 B = cross(N, T);

    mat3 viewRot = transpose(mat3(mViewInv));
    vec2 focal = vec2(mProj[0][0], mProj[1][1]);

    float occ = 0.0;
    for (int i = 0; i < TAPS; i++) {
        float fi = (float(i) + 0.5) / float(TAPS);
        // cosine-weighted hemisphere: a golden-angle spiral on the disc, lifted
        float rd = sqrt(fi);
        float a = float(i) * 2.39996323;
        vec3 dir = T * (rd * cos(a)) + B * (rd * sin(a)) + N * sqrt(max(0.0, 1.0 - fi));
        float s = r * mix(0.15, 1.0, fract(fi + j) * fract(fi + j));
        vec3 q = p + dir * s;

        vec3 vq = viewRot * q;
        if (-vq.z <= 1e-3) continue;
        vec2 uq = 0.5 * focal * vq.xy / -vq.z + 0.5;
        if (any(lessThan(uq, vec2(0.0))) || any(greaterThan(uq, vec2(1.0)))) continue;
        float dScene = texture(texDepth, uq).x;
        if (dScene <= 0.0) continue;
        float dTap = length(q);
        float behind = dTap - dScene;            // > 0: the tap is inside something
        if (behind > biasHere) {
            occ += smoothstep(0.0, 1.0, r / max(behind, 1e-4));  // far behind: an unrelated occluder
        }
    }
    float ao = 1.0 - strength * occ / float(TAPS);
    // Fade out toward maxDistance, where the radius is a fraction of a pixel
    ao = mix(ao, 1.0, smoothstep(0.6 * maxDistance, maxDistance, depth));
    outColor = vec4(ao, ao, ao, 1.0);
}
