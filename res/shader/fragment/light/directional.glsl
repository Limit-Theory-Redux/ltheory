#include fragment
#include deferred
#include math
#include pbr
#include space_fog
#include star_shadow

in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
    vec3 lightDir;    // normalized direction FROM light TO scene (toward objects)
    vec3 lightColor;  // light color and intensity
    vec4 occluders[8];  // bodies that cast shadows: camera-relative centre, radius
    int occluderCount;
    vec4 occluderShine[8];  // the colour each body reflects (its albedo), rgb
    // The star's shadow map (RenderCoreSystem:starShadows; see star_shadow.glsl)
    vec4 shadowR;            // xyz: light-space axis across the light
    vec4 shadowU;            // xyz: the other one
    vec4 shadowF;            // xyz: along the light, toward the scene
    vec4 shadowCascades[3];  // x, y: centre along R, U; z: half extent; w: world units per texel
    vec4 shadowInfo;         // x: cascades (0: off), y: texels per cascade side, z: normal offset, w: depth bias (texels)
    // The star's specular reflection per lit material (Diffuse, Metal, Ice, Paint lanes; SpaceLightConfig
    // `starSpecular`): its strength, and the surface's reflectance looking straight at it
    vec4 specular;
    vec4 specularF0;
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
uniform sampler2D texAlbedo;    // what each surface scatters (its light is radiance: albedo times light)
uniform sampler2D texNormalMat;
uniform sampler2D texDepth;
uniform sampler2D texAO;        // light/ssao: the share of the sky each point sees
uniform sampler2D texShadow;    // light/shadow_depth: the casters' depth along the light, a cascade per square

// How much of the star's light reaches p past the ships, rocks and stations:
// the cascade that holds p (the near one first), a 4x4 tent of depth tests
// round its texel. p is pushed off the surface along the normal and the test
// given some slack (both in texels of the cascade) against self-shadowing.
float starShadow(vec3 p, vec3 N, vec3 L) {
  if (shadowInfo.x <= 0.0) return 1.0;
  float size = shadowInfo.y;
  int count = int(shadowInfo.x);
  for (int c = 0; c < 3; c++) {
    if (c >= count) break;
    vec4 cas = shadowCascades[c];
    float texel = cas.w;
    float slope = 1.0 - abs(dot(N, L));
    vec3 q = p + N * (shadowInfo.z * texel * (0.5 + slope));
    vec3 ls = shadowLightSpace(q, shadowR.xyz, shadowU.xyz, shadowF.xyz);
    vec2 xy = (ls.xy - cas.xy) / cas.z;           // -1..1 in the cascade
    float edge = max(abs(xy.x), abs(xy.y));
    if (edge >= 0.97) continue;
    // Texel coordinates in the atlas: cascade c is the c-th square. The shadow
    // pass's clip-space +y lands on the atlas's last row (texelFetch counts rows
    // from the bottom, as GL does), so rows run with xy.y
    vec2 tc = vec2(xy.x * 0.5 + 0.5, 0.5 + xy.y * 0.5) * size - 0.5;
    vec2 base = floor(tc);
    vec2 f = tc - base;
    float bias = shadowInfo.w * texel * (1.0 + 2.0 * slope);
    float lit = 0.0;
    float wsum = 0.0;
    for (int j = -1; j <= 2; j++) {
      float wy = j == -1 ? 1.0 - f.y : (j == 2 ? f.y : 1.0);
      for (int i = -1; i <= 2; i++) {
        float wx = i == -1 ? 1.0 - f.x : (i == 2 ? f.x : 1.0);
        ivec2 t = ivec2(clamp(base + vec2(i, j), vec2(0.0), vec2(size - 1.0)));
        t.x += c * int(size);
        float d = texelFetch(texShadow, t, 0).x;
        lit += wx * wy * (ls.z - bias <= d ? 1.0 : 0.0);
        wsum += wx * wy;
      }
    }
    float vis = lit / wsum;
    // Fade out toward the far cascade's rim, where the map ends
    if (c == count - 1) vis = mix(vis, 1.0, smoothstep(0.85, 0.97, edge));
    return vis;
  }
  return 1.0;
}

#include ssao_upsample

void main () {
  vec4 normalMat = texture(texNormalMat, uv);
  // The sky and whatever has its own light take none
  if (normalMat.w == Material_NoShade) {
    outColor = vec4(0.0, 0.0, 0.0, 1.0);
    return;
  }
  float depth = texture(texDepth, uv).x;
  vec3 N = decodeNormal(normalMat.xy);
  float rough = normalMat.z;
  float mat = normalMat.w;

  vec3 p = worldOrigin + depth * normalize(worldDir);
  vec3 L = -lightDir;  // direction toward light

  float vis = lightVisibility(p, L);
  vec3 tintedLight = lightColor * nebulaLightTint(L, surfaceLightTint);

  float NdotL = max(0.0, dot(N, L));
  // The ships', rocks' and stations' shadows (only where the light falls)
  if (NdotL * vis > 0.0) vis *= starShadow(p, N, L);
  // The diffuse light, and the star's highlight (a glint on smooth plating, a broad sheen on rough)
  float spec = materialLane(specular, mat);
  float glint = 0.0;
  if (spec > 0.0 && NdotL * vis > 0.0) {
    glint = spec * ggxSpecular(N, normalize(eye - p), L, clamp(rough, 0.04, 1.0), materialLane(specularF0, mat));
  }
  // Planetshine is light from a large part of the sky: occluded like the ambient. The highlight is
  // in the surface's specular colour (a metal's own, white off paint, rock and ice).
  vec3 albedo = texture(texAlbedo, uv).xyz;
  float lit = mat == Material_Diffuse ? roughDiffuse(N, normalize(eye - p), L) : NdotL;
  vec3 light = tintedLight * (albedo * (lit * vis + planetshine(p, N, L) * ambientOcclusion(uv, depth))
    + specularColor(albedo, mat) * glint * vis);

  outColor = vec4(light, 1.0);
}
