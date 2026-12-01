#include fragment
#include deferred
#include gamma
#include space_fog
#include fog


in vec3 worldOrigin;
in vec3 worldDir;

#group 3
uniform sampler2D texAlbedo;
uniform sampler2D texDepth;
uniform sampler2D texLighting;
uniform sampler2D texSky;       // light/fog_integrate's outSky: r the haze's share of the nebula's colour, g what else lets through

const float ambientLightingScale = 1;

void main() {
  vec3 albedo = texture(texAlbedo, uv).xyz;
  vec3 light = texture(texLighting, uv).xyz;
  float depth = texture(texDepth, uv).x;

  vec3 c = albedo * light;

  vec3 ambientColor = vec3(0.0025, 0.0025, 0.0025) * ambientLightingScale;
  vec3 ambientLighting = ambientColor * albedo;

  // Through the space fog (include/fog: the froxel grid at this pixel's depth).
  if (depth > 0.0 && depth < 0.5 * farPlane) {
    vec4 fog = fogAt(uv, depth);
    c = c * fog.a + fog.rgb;
  } else {
    // The backdrop is the nebula itself: the haze softens it (spaceSkyHaze)
    // instead of hiding it, and its nebula colour is taken back out; the
    // clouds and storms in front of it hide it, and everything adds its light.
    vec3 V = normalize(worldDir);
    vec4 fog = fogAt(uv, fogGridFar);
    ivec2 size = textureSize(texSky, 0);
    vec2 sky = vec2(0.0, 1.0);
    if (size.x >= fogGridTilesX) {
      vec2 cells = vec2(size) / vec2(float(fogGridTilesX), float(fogGridTilesY));
      sky = textureLod(texSky, fogGridAtlasUV(uv, fogGridSlices - 1, cells), 0.0).xy;
    }
    if (depth > 0.0) c = mix(c, spaceBackdropHaze(V), spaceSkyHaze);
    c = c * sky.y + max(fog.rgb - spaceFogColor(V) * sky.x, vec3(0.0));
  }

  // A mild saturation grade: the scene in the nebula's colour, deeper.
  float lumC = dot(c, vec3(0.2126, 0.7152, 0.0722));
  c = max(mix(vec3(lumC), c, 1.25), vec3(0.0));

  c += ambientLighting;

  outColor = vec4(c, 1.0);
}
