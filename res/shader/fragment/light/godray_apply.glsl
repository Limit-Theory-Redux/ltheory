#include fragment
#include godrays

/* -- God rays, 2: onto the scene ------------------------------------------------
   The marched light (light/godray_march), upsampled, added to the HDR scene
   before bloom and tone mapping, faded as the star leaves the screen or goes
   behind the camera.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
    vec3 tint;        // the star's light colour times the rays' strength
    float pad;
};

#group 3
uniform sampler2D texRays;

void main() {
    outColor = vec4(godRayFade() * tint * texture(texRays, uv).xyz, 1.0);
}
