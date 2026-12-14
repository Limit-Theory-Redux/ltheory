#include fragment
#include color
#include deferred
#include gamma
#include math
#include pbr
#include space_fog


in vec3 worldOrigin;
in vec3 worldDir;

#group 2
// The ambient light (the sky's: the nebula's maps) each kind of surface takes, one lane per lit material
// (Diffuse, Metal, Ice, Paint), from SpaceLightConfig `ambient`:
//   ambientDiffuse    the sky's light falling on the surface (its irradiance about the normal);
//   ambientReflection the sky seen in the surface along the reflected view, blurred by its roughness
//                     and weighted by how much of it the surface reflects at that angle;
//   ambientF0         the surface's reflectance looking straight at it (0.04 paint and rock, 1 a
//                     metal whose colour tints what it reflects);
//   ambientHaze       the sunlit haze's glow round the surface (include/space_fog
//                     `spaceFogGlowAmbient`), on its diffuse light and in its reflection.
// hazeLightDir: xyz toward the star (w 1: a star lights the haze); hazeLightColor: its light.
layout(std140) uniform Params {
    vec4 ambientDiffuse;
    vec4 ambientReflection;
    vec4 ambientF0;
    vec4 ambientHaze;
    vec4 hazeLightDir;
    vec4 hazeLightColor;
};

#group 3
uniform sampler2D texAlbedo;    // what each surface scatters (its light is radiance: albedo times light)
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;
uniform sampler2D texAO;        // light/ssao: the share of the sky each point sees

#include ssao_upsample

// The mip of the environment map that blurs it as much as a surface of this roughness does.
const float envMapBlurMips = 9.0;

void main () {
  vec4 normalMat = texture(texNormalMat, uv);
  float depth = texture(texDepth, uv).x;
  vec3 N = decodeNormal(normalMat.xy);
  float rough = clamp(normalMat.z, 0.0, 1.0);
  float mat = normalMat.w;
  vec3 pos = worldOrigin + depth * normalize(worldDir);
  vec3 V = normalize(pos - eye);
  vec3 R = normalize(reflect(V, N));

  vec3 albedo = texture(texAlbedo, uv).xyz;
  vec3 light = vec3(0.0);

  // Lit by itself (and the backdrop, which nothing was drawn over): its albedo is its light
  if (mat == Material_NoShade || depth <= 0.0) {
    light = albedo;
  } else {
    // The ambient occlusion keeps the sky's light out of creases and contact points, so forms read
    // without flattening the dark side.
    float ao = ambientOcclusion(uv, depth);
    float diffuse = materialLane(ambientDiffuse, mat);
    float reflection = materialLane(ambientReflection, mat);
    float haze = hazeLightDir.w > 0.5 ? materialLane(ambientHaze, mat) : 0.0;
    if (diffuse > 0.0) {
      light += albedo * diffuse * linear(textureLod(irMap, N, 8.0).xyz) * ao;
    }
    if (haze > 0.0) {
      light += albedo * haze * spaceFogGlowAmbient(N, hazeLightDir.xyz, hazeLightColor.rgb) * ao;
    }
    if (reflection > 0.0) {
      vec2 brdf = envBRDF(max(dot(N, -V), 1e-4), rough);
      float share = materialLane(ambientF0, mat) * brdf.x + brdf.y;
      vec3 sky = linear(textureLod(envMap, R, rough * envMapBlurMips).xyz);
      // The haze glows in it too: what the eye would see of the haze looking along R
      if (haze > 0.0) sky += haze * spaceFogGlowLight(R, hazeLightDir.xyz, hazeLightColor.rgb);
      light += specularColor(albedo, mat) * reflection * share * sky * ao;
    }
  }

  outColor = vec4(light, 1.0);
}
