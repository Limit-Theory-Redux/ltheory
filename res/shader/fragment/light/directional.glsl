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
    vec4 occluderShine[8];  // the colour each body reflects (its albedo), rgb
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

// Planetshine: the light the bodies' sunlit sides throw back on p (a planet
// fills the sky of whatever is near it). Each body is a Lambertian sphere of
// its own colour (occluderShine): what reaches p falls off with the solid angle it fills,
// (R/d)^2, and with how much of its lit side p sees (the Lambert sphere's
// phase law). The surface takes it wrapped by the body's apparent size: a big
// planet close by lights a surface even turned partly away from its centre.
vec3 planetshine(vec3 p, vec3 N, vec3 L) {
  vec3 sum = vec3(0.0);
  for (int i = 0; i < 8; i++) {
    if (i >= occluderCount) break;
    vec3 toC = occluders[i].xyz - p;
    float d = length(toC);
    float R = occluders[i].w;
    if (d <= R) continue;
    vec3 Lp = toC / d;
    float cosA = clamp(dot(-Lp, L), -1.0, 1.0);    // phase angle: body->p vs body->sun
    float a = acos(cosA);
    float phase = (sin(a) + (PI - a) * cosA) / PI;  // 1 full, 0 new
    float sinR = R / d;
    float wrap = sinR;
    float facing = clamp((dot(N, Lp) + wrap) / (1.0 + wrap), 0.0, 1.0);
    sum += occluderShine[i].rgb * ((2.0 / 3.0) * sinR * sinR * phase * facing);
  }
  return sum;
}

#group 3
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;
uniform sampler2D texAO;        // light/ssao: the share of the sky each point sees

#include ssao_upsample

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

  if (mat == Material_Diffuse || mat == Material_Metal) {
    // (metal: simple diffuse for now, cookTorrance can be added later)
    float NdotL = max(0.0, dot(N, L));
    // Planetshine is light from a large part of the sky: occluded like the ambient
    light += tintedLight * (NdotL * vis + planetshine(p, N, L) * ambientOcclusion(uv, depth));
  }

  outColor = vec4(light, 1.0);
}
