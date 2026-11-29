#include fragment
#include deferred
#include math
#include pbr
#include space_fog

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;    // normalized direction FROM light TO scene (toward objects)
    vec3 lightColor;  // light color and intensity
    vec4 occluders[8];  // bodies that cast shadows: camera-relative centre, radius
    int occluderCount;
};

// How much of the light reaches p past the occluding spheres (planets, moons):
// the ray toward the light against each sphere, with a penumbra that widens
// behind the body (the light's disc seen past its limb).
float lightVisibility(vec3 p, vec3 L) {
  float vis = 1.0;
  for (int i = 0; i < 8; i++) {
    if (i >= occluderCount) break;
    vec3 oc = occluders[i].xyz - p;
    float R = occluders[i].w;
    float t = dot(oc, L);
    if (t <= 0.0) continue;
    float d = length(oc - L * t);
    float pen = R * 0.02 + t * 0.012;
    vis *= smoothstep(R - pen, R + pen, d);
  }
  return vis;
}

#group 3
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;

void main () {
  vec4 normalMat = texture(texNormalMat, uv);
  float depth = texture(texDepth, uv).x;
  vec3 N = decodeNormal(normalMat.xy);
  float rough = normalMat.z;
  float mat = normalMat.w;

  vec3 p = worldOrigin + depth * normalize(worldDir);
  vec3 L = -lightDir;  // direction toward light

  vec3 light = vec3(0.0);
  float vis = lightVisibility(p, L) ;
  vec3 tintedLight = lightColor * nebulaLightTint(L, spaceLightTint);

  if (mat == Material_Diffuse) {
    float NdotL = max(0.0, dot(N, L));
    light += tintedLight * NdotL * vis;
  }

  else if (mat == Material_Metal) {
    float NdotL = max(0.0, dot(N, L));
    light += tintedLight * NdotL * vis;  // simple diffuse for now, cookTorrance can be added later
  }

  outColor = vec4(light, 1.0);
}
