#include fragment
#include godrays

/* -- God rays, 2: onto the scene ------------------------------------------------
   The marched light (light/godray_march), upsampled with a tent over the 3x3
   texels round each pixel (four bilinear taps; it averages the march's grain
   away), added to the HDR scene before bloom and tone mapping, faded as the
   star leaves the screen or goes behind the camera.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec3 tint;        // the rays' strength (their colour is the scene's own round the star)
    float pad;
};

#group 3
uniform sampler2D texRays;

void main() {
    vec2 h = 0.5 / vec2(textureSize(texRays, 0));
    vec3 marched = 0.25 * (texture(texRays, uv + vec2(-h.x, -h.y)).xyz + texture(texRays, uv + vec2(h.x, -h.y)).xyz
                         + texture(texRays, uv + vec2(-h.x, h.y)).xyz + texture(texRays, uv + vec2(h.x, h.y)).xyz);
    vec3 rays = godRayFade() * tint * marched;
    // Never add a NaN or an infinity to the scene: bloom would spread it over the screen.
    if (!all(equal(rays, rays)) || any(greaterThan(rays, vec3(65504.0)))) rays = vec3(0.0);
    outColor = vec4(rays, 1.0);
}
