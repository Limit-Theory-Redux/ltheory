#include fragment
#include gamma
#include math
#include sky_lod
#include space_fog
#include draw_block

/* -- A wormhole a ship holds open, over the lit picture ---------------------------
   (`OwnWormholeSystem`) What lies behind the opening is seen through the space it bends: light that passes near it is
   turned toward it, so what stands at the angle b from its middle shows at theta where b = theta - E^2 / theta. Stars
   near the rim are drawn aside and crowd round it, those behind it show mirrored further in, and all of
   them slide round it as the eye moves. Nothing is added to them: bending moves light, it makes none. The gas
   round it (light/wormhole_gas) goes over that.

   The opening is a disc, seen from the side an ellipse, and space is bent round it in that shape. What stands nearer
   than the opening is left where it is; where the way bent leads to such a thing, or off the screen, the sky
   itself is read. Small on the screen its inside is drawn here too, a disc of the tunnel's mist.

   The values are include/wormhole_gas's, and drawUser[6]: z how much of its inside is drawn here, w how much of all
   this is (0..1: from far off a point of light takes its place). */

in vec3 worldDir;

#group 3
uniform sampler2D texDepth;
uniform sampler2D texScene; // the picture so far
uniform sampler2D texGas;

// Where the bending ends (the opening's radii), and the most the light is turned back over the middle.
const float kBentFar = 3.4;
const float kMostBack = 3.0;

float sceneAt(vec2 at) {
  float d = texture(texDepth, at).x;
  return d <= 0.0 ? farPlane : d;
}

// How far off the opening is in the way `d` (its plane; a far place where it isn't crossed), and whether that is in it.
vec2 planeAt(vec3 d) {
  float slant = dot(d, drawUser[1].xyz);
  if (abs(slant) < 1e-4) return vec2(1e9, 0.0);
  float t = dot(drawUser[0].xyz, drawUser[1].xyz) / slant;
  if (t <= 0.0) return vec2(1e9, 0.0);
  float rho = length(d * t - drawUser[0].xyz) / drawUser[0].w;
  return vec2(t, rho < 1.04 * drawUser[3].y ? 1.0 : 0.0);
}

// The gas at this pixel, from the four texels round it that were marched to about its depth.
vec4 gasHere(float depth) {
  ivec2 size = textureSize(texGas, 0), dsize = textureSize(texDepth, 0);
  vec2 at = uv * vec2(size) - 0.5;
  ivec2 first = ivec2(floor(at));
  vec2 f = at - vec2(first);
  vec4 sum = vec4(0.0);
  float all = 0.0;
  for (int k = 0; k < 4; ++k) {
    ivec2 o = ivec2(k & 1, k >> 1);
    ivec2 px = clamp(first + o, ivec2(0), size - 1);
    float there = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(px) + 0.5) / vec2(size), dsize), 0).x);
    float w = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y) + 1e-3;
    w /= 1.0 + 64.0 * abs(there - depth) / min(there, depth);
    sum += w * texelFetch(texGas, px, 0);
    all += w;
  }
  return sum / all;
}

void main() {
  vec3 V = normalize(worldDir), C = drawUser[0].xyz;
  float R = drawUser[0].w, away = length(C);
  vec3 z = drawUser[1].xyz;
  float scene = sceneAt(uv);
  vec3 picture = texture(texScene, uv).rgb;
  outColor = vec4(picture, 1.0);
  // Nowhere near it.
  float along = dot(V, C), far = kBentFar + (drawUser[4].w > 0.0 ? drawUser[4].x : 0.0) + 1.0;
  if (dot(C, C) - along * along > pow2(far * R) || (along < 0.0 && away > far * R)) return;
  // What is in the opening, before it or behind it stands where it is.
  vec2 plane = planeAt(V);
  bool isPast = plane.y > 0.5 ? scene > plane.x * 1.002 : scene > away;

  // The picture behind it, bent.
  vec3 bent = vec3(0.0), toC = C / max(away, 1e-9);
  float shown = 0.0, E = drawUser[5].x, facing = dot(V, toC);
  if (E > 0.0 && facing > 0.05 && away > 0.2 * R && isPast) {
    vec3 p = (V * (away / facing) - C) / R;
    // Across the way the disc leans, and along it.
    float face = dot(toC, z);
    vec3 lean = z - toC * face;
    float l = length(lean);
    vec3 e1 = l > 1e-3 ? lean / l
                       : normalize(cross(toC, abs(toC.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
    vec3 e2 = cross(toC, e1);
    float thin = max(abs(face), 0.35);
    vec2 q = vec2(dot(p, e1) / thin, dot(p, e2));
    float r = length(q);
    if (r < kBentFar) {
      float back = min(E * E / max(r * r, 1e-4), kMostBack) * (1.0 - smoothstep(0.45 * kBentFar, kBentFar, r));
      vec2 at = q * (1.0 - back);
      vec3 to = C + (e1 * (at.x * thin) + e2 * at.y) * R;
      vec4 clip = mProj * (mView * vec4(to, 1.0));
      vec2 there = 0.5 + 0.5 * clip.xy / max(clip.w, 1e-9);
      bool inPicture = drawUser[5].w > 0.5 && clip.w > 0.0 && there == clamp(there, 0.002, 0.998);
      if (inPicture && planeAt(normalize(to)).y < 0.5 && sceneAt(there) > away) {
        bent = texture(texScene, there).rgb;
      } else {
        bent = skyBrightness * linear(textureLod(envMap, normalize(to), skyLod(0.5)).rgb);
      }
      // Turned too little to see further out: the picture itself, so its edge never shows.
      shown = 1.0 - smoothstep(0.8 * kBentFar, kBentFar, r);
    }
  }

  // Its inside from far off: the tunnel's light from before it, dim mist from behind.
  float inside = drawUser[6].z * drawUser[3].y;
  float slant = dot(V, z);
  if (inside > 0.0 && abs(slant) > 1e-4) {
    float t = dot(C, z) / slant;
    float rho = length(V * t - C) / (R * max(drawUser[3].y, 1e-3));
    // As far as a pixel tells.
    float edge = max(drawUser[5].z * t / (R * max(drawUser[3].y, 1e-3)), 0.03);
    float disc = t > 0.0 && t <= scene * 1.0005 ? drawUser[6].z * (1.0 - smoothstep(1.0 - edge, 1.0 + edge, rho)) : 0.0;
    vec3 mist = slant < 0.0 ? mix(vec3(0.05, 0.07, 0.20), vec3(0.14, 0.17, 0.52), rho * rho) : vec3(0.02, 0.03, 0.08);
    bent = mix(bent * shown, mist, disc);
    shown = mix(shown, 1.0, disc);
    bent /= max(shown, 1e-4);
  }

  vec4 gas = gasHere(fogDepthOf(scene));
  outColor.rgb = mix(picture, mix(picture, bent, shown) * gas.a + gas.rgb, drawUser[6].w);
}
