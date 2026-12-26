#include fragment
#include color
#include deferred
#include gamma
#include math
#include pbr
#include space_fog
#include fog_grid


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
//   ambientCloud      the light of the clouds and storms round the surface (`cloudLight`), on its
//                     diffuse light and in its reflection.
// hazeLightDir: xyz toward the star (w 1: a star lights the haze); hazeLightColor: its light.
// cloudGrid: xy the froxel grid's cells per tile (0 while the fog is off), z how far round the surface
// its media light it (world units), w how many froxels apart the samples of them lie.
layout(std140) uniform Params {
    vec4 ambientDiffuse;
    vec4 ambientReflection;
    vec4 ambientF0;
    vec4 ambientHaze;
    vec4 ambientCloud;
    vec4 hazeLightDir;
    vec4 hazeLightColor;
    vec4 cloudGrid;
};

#group 3
uniform sampler2D texAlbedo;    // what each surface scatters (its light is radiance: albedo times light)
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;
uniform sampler2D texAO;        // light/ssao: the share of the sky each point sees
uniform sampler2D texMedia;     // light/fog_fill's media this frame: rgb glow, a extinction, per world unit
uniform sampler2D texHaze;      // light/fog_fill's haze this frame: a the share of texMedia's light alike every way

#include ssao_upsample

// The mip of the environment map that blurs it as much as a surface of this roughness does.
const float envMapBlurMips = 9.0;

// The light the clouds and storms round a point send onto it, the same from every side: what their
// glow adds up to over `cloudGrid.z`, less what their own gas and dust hide of it on the way. Their
// media are read in the froxel at the point, in those either side of it across the screen and in
// those just in front of it and behind it, so a hull silhouetted against a glowing cloud takes on its
// light. Each froxel's light is
// taken as it shines every way (texHaze's a), not as the view's ray sees it: a cloud lit from behind
// the hull is no brighter on it for being looked at toward the star. The haze's own glow is apart
// (`spaceFogGlowAmbient`).
vec4 cloudMedia(vec2 xy, int slice, vec2 cells) {
  vec2 at = fogGridAtlasUV(xy, slice, cells);
  vec4 media = textureLod(texMedia, at, 0.0);
  return vec4(media.rgb * textureLod(texHaze, at, 0.0).a, media.a);
}

vec3 cloudLight(vec2 xy, float dist) {
  vec2 cells = cloudGrid.xy;
  vec2 across = cloudGrid.w / cells;
  int k = clamp(int(fogGridSliceOf(dist)), 0, fogGridSlices - 1);
  // As far in front of it as behind it, so the side the eye sees it from doesn't count: behind a
  // hull lit by the star lies its own shadow, behind its dark side the sunlit medium
  vec4 sum = cloudMedia(xy, k, cells);
  sum += cloudMedia(xy, max(k - 1, 0), cells);
  sum += cloudMedia(xy, min(k + 1, fogGridSlices - 1), cells);
  sum += cloudMedia(xy + vec2(across.x, 0.0), k, cells);
  sum += cloudMedia(xy - vec2(across.x, 0.0), k, cells);
  sum += cloudMedia(xy + vec2(0.0, across.y), k, cells);
  sum += cloudMedia(xy - vec2(0.0, across.y), k, cells);
  vec4 media = max(sum / 7.0, vec4(0.0));
  float reach = cloudGrid.z;
  // The glow over the reach, each part of it dimmed by the media between it and the point
  float tau = media.a * reach;
  float path = tau > 1e-4 ? (1.0 - exp(-tau)) / media.a : reach;
  return media.rgb * path;
}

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
    float cloud = cloudGrid.x > 0.0 ? materialLane(ambientCloud, mat) : 0.0;
    vec3 clouds = cloud > 0.0 ? cloud * cloudLight(uv, depth) : vec3(0.0);
    if (diffuse > 0.0) {
      light += albedo * diffuse * skyBrightness * linear(textureLod(irMap, N, 8.0).xyz) * ao;
    }
    if (haze > 0.0) {
      light += albedo * haze * spaceFogGlowAmbient(N, hazeLightDir.xyz, hazeLightColor.rgb) * ao;
    }
    light += albedo * clouds * ao;
    if (reflection > 0.0) {
      vec2 brdf = envBRDF(max(dot(N, -V), 1e-4), rough);
      float share = materialLane(ambientF0, mat) * brdf.x + brdf.y;
      vec3 sky = skyBrightness * linear(textureLod(envMap, R, skyLod(rough * envMapBlurMips)).xyz);
      // The haze glows in it too: what the eye would see of the haze looking along R
      if (haze > 0.0) sky += haze * spaceFogGlowLight(R, hazeLightDir.xyz, hazeLightColor.rgb);
      sky += clouds;
      light += specularColor(albedo, mat) * reflection * share * sky * ao;
    }
  }

  outColor = vec4(light, 1.0);
}
