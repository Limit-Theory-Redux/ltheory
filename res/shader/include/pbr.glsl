#ifndef include_pbr
#define include_pbr

#include math
#include random

/* (Approximate) GGX microsurface distribution sample in NTB frame.
   w : GGX width (1.0 = maximally diffuse) */
vec3 ggx (vec2 uv, float w) {
  float yaw = TAU * uv.x;
  float pitch = atan(w * sqrt(uv.y), sqrt(1.0 - uv.y));
  float sp = sin(pitch);
  return vec3(cos(pitch), sp * sin(yaw), sp * cos(yaw));
}

/* Cook-Torrance model. Pulled from LTC++, likely needs to be double-checked for
   correctness. */
float cookTorrance(vec3 L, vec3 position, vec3 N, float R2, float spec) {
  vec3 V = normalize(eye - position);
  vec3 H = normalize(L + V);

  float NL = max(0.0000001, dot(N, L));
  float NH = max(0.000001, dot(N, H));
  float NV = max(0.000001, dot(N, V));
  float VH = max(0.000001, dot(V, H));
  float NH2 = NH * NH;

  float G1 = (2.0 * NH * NV) / VH;
  float G2 = (2.0 * NH * NL) / VH;
  float geom = min(1.0, min(G1, G2));

  float denom = 4.0 * R2 * NH2 * NH2;
  float num = exp((NH2 - 1.0) / (R2 * NH2));
  float rough = num / denom;

  float fs = pow(saturate(1.0 - VH), 5.0);
  float fsg = exp2((-5.55473 * VH - 6.98316) * VH);
  float fresnel = mix(1.0, fsg, 0.25);

  float speccoef = fresnel * (geom * rough) / (NV * NL * 3.14159);
  return NL * mix(1.0, speccoef, spec);
}

/* The star's specular reflection off a surface (GGX microfacets, Smith's
   height-correlated visibility, Schlick's Fresnel): the radiance it sends to the
   eye per unit of light arriving, times N.L. `rough` is perceptual roughness
   (0 mirror, 1 matte), `f0` the reflectance looking straight at it. */
float ggxSpecular(vec3 N, vec3 V, vec3 L, float rough, float f0) {
  vec3 H = normalize(L + V);
  float NL = max(dot(N, L), 0.0);
  float NV = max(dot(N, V), 1e-4);
  float NH = max(dot(N, H), 0.0);
  float VH = max(dot(V, H), 0.0);
  float a = max(rough * rough, 2e-3);
  float a2 = a * a;
  float d = NH * NH * (a2 - 1.0) + 1.0;
  float D = a2 / (PI * d * d);
  float vis = 0.5 / max(NL * (NV * (1.0 - a) + a) + NV * (NL * (1.0 - a) + a), 1e-5);
  float F = f0 + (1.0 - f0) * pow(1.0 - VH, 5.0);
  return D * vis * F * NL;
}

/* The light matte, rough ground scatters toward the eye, times N.L: rock and its dust, whose grains
   shade one another (Oren and Nayar's model, in Fujii's form; slopes of about 34 degrees). Lit from
   behind the eye it is as bright as plain matte paint and flatter; lit from the far side about half
   as bright, where paint would gleam. */
float roughDiffuse(vec3 N, vec3 V, vec3 L) {
  const float A = 0.739, B = 0.36;
  float NL = max(dot(N, L), 0.0);
  float NV = max(dot(N, V), 0.0);
  float s = dot(L, V) - NL * NV;
  return NL * max(A + B * s / (s > 0.0 ? max(max(NL, NV), 1e-3) : 1.0), 0.0);
}

/* The share of the environment a surface reflects toward the eye, averaged
   over its microfacets (Karis's analytic fit of the split-sum environment
   BRDF): reflectance f0 * x + y. */
vec2 envBRDF(float NV, float rough) {
  const vec4 c0 = vec4(-1.0, -0.0275, -0.572, 0.022);
  const vec4 c1 = vec4(1.0, 0.0425, 1.04, -0.04);
  vec4 r = rough * c0 + c1;
  float a004 = min(r.x * r.x, exp2(-9.28 * NV)) * r.x + r.y;
  return vec2(-1.04, 1.04) * a004 + r.zw;
}

#endif
