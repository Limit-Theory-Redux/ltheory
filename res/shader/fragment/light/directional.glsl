#include fragment
#include deferred
#include math
#include pbr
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

  else if (mat == Material_Metal) {
    vec3 V = normalize(eye - p);
    vec3 H = normalize(L + V);
    float NdotL = max(0.0, dot(N, L));
    float NdotV = max(0.001, dot(N, V));
    float NdotH = max(0.0, dot(N, H));
    float VdotH = clamp(dot(V, H), 0.0, 1.0);

    float r = clamp(rough, 0.18, 0.96);
    float a = r * r;
    float a2 = a * a;
    float denom = NdotH * NdotH * (a2 - 1.0) + 1.0;
    float D = a2 / max(3.14159265 * denom * denom, 0.0003);
    float k = (r + 1.0) * (r + 1.0) * 0.125;
    float G = (NdotL / (NdotL * (1.0 - k) + k)) * (NdotV / (NdotV * (1.0 - k) + k));
    float F = mix(0.32, 1.0, pow(max(1.0 - VdotH, 1e-4), 5.0));
    float spec = min((D * G * F) / max(4.0 * NdotL * NdotV, 0.001), 3.6);

    float diffScale = mix(0.66, 0.94, r);
    float specScale = mix(1.05, 0.14, r);
    light += lightColor * (NdotL * diffScale + NdotL * spec * specScale);

    // Rim: the star grazing the hull's silhouette when it is behind or
    // beside it, a thin bright outline that shows its shape against space
    float rim = pow(max(1.0 - NdotV, 0.0), 4.0) * smoothstep(-0.2, 0.6, dot(L, -V)) * smoothstep(-0.25, 0.15, dot(N, L));
    light += lightColor * rim * mix(0.55, 0.25, r);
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

  outColor = vec4(light, 1.0);
}
