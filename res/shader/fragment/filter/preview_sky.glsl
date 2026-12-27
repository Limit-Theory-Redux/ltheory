// A piece of the sky for a small picture (`Render/PicturePreview`): the environment map as a camera looking
// along `forward` sees it, with the haze that lies over the backdrop, as the light the scene holds.
#include fragment
#include space_fog

#group 2
layout(std140) uniform Params {
    vec3 forward;
    vec3 right;   // to the picture's right edge, per unit forward
    vec3 up;      // to its top edge
    float gain;   // what the map's light is times (`RenderCoreSystem:skyGain`)
    float haze;   // the haze's strength (`RenderCoreSystem:hazeStrength`)
};

void main() {
    vec2 q = uv * 2.0 - 1.0;
    vec3 dir = normalize(forward + q.x * right + q.y * up);
    vec3 sky = gain * linear(texture(envMap, dir).xyz);
    vec3 veil = spaceHazeColour(gain * spaceHazeLight(dir, spaceHazeLod, 0.0));
    outColor = vec4(mix(sky, veil, spaceSkyHazeAt(haze)), 1.0);
}
