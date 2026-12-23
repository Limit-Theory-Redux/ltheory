#include fragment
#include deferred
#include math
#include ship_brdf

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;    // normalized direction FROM light TO scene (toward objects)
    vec3 lightColor;  // light color and intensity
};

#group 3
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;
uniform sampler2D texAlbedo;

void main () {
  vec4 normalMat = texture(texNormalMat, uv);
  float depth = texture(texDepth, uv).x;
  vec3 N = decodeNormal(normalMat.xy);
  float rough = normalMat.z;
  float mat = normalMat.w;

  vec3 p = worldOrigin + depth * normalize(worldDir);
  vec3 L = -lightDir;  // direction toward light

  vec3 light = vec3(0.0);

  if (mat == Material_Diffuse) {
    float NdotL = max(0.0, dot(N, L));
    if (NdotL > 0.0 && rough < 0.99) {
      vec3 albedo = textureLod(texAlbedo, uv, 0.0).rgb;
      vec3 V = normalize(eye - p);
      light += lightColor * dielectricRockLight(albedo, rough, N, V, L);
    } else {
      light += lightColor * NdotL;
    }
  }

  else if (isShip(mat)) {
    vec4 surface = texture(texAlbedo, uv);
    vec3 albedo = shipAlbedo(surface.rgb);
    float metal = shipMetalness(mat);
    vec3 V = normalize(eye - p);
    vec3 sun = lightColor * kShipSun;
    light += sun * shipLight(albedo, metal, rough, N, V, L);

    // Rim: the star grazing the silhouette from behind or beside the hull.
    // A highlight, so dark paint dims it only so far.
    float NdotV = max(0.001, dot(N, V));
    float rim = pow(max(1.0 - NdotV, 0.0), 4.0) * smoothstep(-0.2, 0.6, dot(L, -V)) * smoothstep(-0.25, 0.15, dot(N, L));
    light += sun * rim * mix(0.16, 0.05, rough) / max(albedo, vec3(0.30));
    light *= surface.a;
  }

  // Additive pass into texLighting: keep alpha at 0.0 to preserve global.glsl's shading mask.
  outColor = vec4(light, 0.0);
}
