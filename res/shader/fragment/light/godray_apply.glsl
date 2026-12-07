#include fragment
#include godrays

/* -- God rays, 2: onto the scene ------------------------------------------------
   The marched light (light/godray_march), upsampled, added to the HDR scene
   before bloom and tone mapping, faded as the star leaves the screen or goes
   behind the camera.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec3 tint;        // the rays' strength (their colour is the scene's own round the star)
    float pad;
};

#group 3
uniform sampler2D texRays;

void main() {
    vec3 rays = godRayFade() * tint * texture(texRays, uv).xyz;
    // Never add a NaN or an infinity to the scene: bloom would spread it over the screen.
    if (!all(equal(rays, rays)) || any(greaterThan(rays, vec3(65504.0)))) rays = vec3(0.0);
    outColor = vec4(rays, 1.0);
}
