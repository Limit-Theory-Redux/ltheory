#include fragment
#include gamma
#include math
#include sky_lod
#include space_fog
#include fog

/* -- A wormhole a ship holds open, over the lit picture ---------------------------
   (`OwnWormholeSystem`) What lies behind the opening is seen through the space it bends: light that passes near it is
   turned toward it, so what stands at the angle b from its middle shows at theta where b = theta - E^2 / theta. Stars
   near the rim are drawn aside and crowd round it, those behind it show mirrored further in, and all of
   them slide round it as the eye moves. Nothing is added to them: bending moves light, it makes none. The gas
   round it (light/wormhole_gas) goes over that.

   The opening is a disc, seen from the side an ellipse, and space is bent round it in that shape. What stands nearer
   than the opening is left where it is. The sky is read from its map, as light/composite lays it under the haze and the
   clouds: those lie mostly before the opening, and are left as they are at the pixel. So the sky here and the sky
   where the bending ends are one, and no edge shows. A planet or a ship that the way bent leads to is read from the
   picture. The tunnel ends in a smooth circle; the torn edge its hole has
   is made here, where both sides of it are known. Small on the screen its inside is drawn here too, a disc of the
   tunnel's mist.

   The values are include/wormhole_gas's, and drawUser[6]: z how much of its inside is drawn here, w how much of all
   this is (0..1: from far off a point of light takes its place). The normal matrix's first value: how many times
   farther off than the opening its tunnel is drawn, 1 unless a ship is seen inside it. Its fifth: 1 where the opening
   has no back. */

in vec3 worldDir;

#group 3
uniform sampler2D texDepth;
uniform sampler2D texScene; // the picture so far
uniform sampler2D texGas;
uniform sampler2D texDetail; // light/fog_detail, as light/composite takes it
uniform sampler2D texSky; // light/fog_integrate's outSky, as light/composite takes it
uniform sampler3D fogNoise; // gen/fog_noise: r smooth, g ridged, b billows, a a second smooth one

#include wormhole_gas

// Where the bending ends (the opening's radii), and the most the light is turned back over the middle.
const float kBentFar = 3.4;
const float kMostBack = 3.0;
// Nearer to the middle than this (the opening's radii) the haze before the sky is read this far out, clear of the
// opening itself.
const float kHazeFrom = 1.35;
// How far from the edge of the opening the picture eases up to it (its radii).
const float kEases = 0.25;
// The least of its own size a thing seen beside the opening keeps.
const float kLeastSlope = 0.5;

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

// The gas at this pixel, from the nine texels round it, those that were marched to about its depth: they share their
// jitter's pattern between them, so none of it shows.
vec4 gasHere(float depth) {
  ivec2 size = textureSize(texGas, 0), dsize = textureSize(texDepth, 0);
  vec2 at = uv * vec2(size);
  ivec2 middle = ivec2(floor(at));
  vec2 f = at - vec2(middle) - 0.5;
  vec4 sum = vec4(0.0);
  float all = 0.0;
  for (int k = 0; k < 9; ++k) {
    ivec2 o = ivec2(k % 3, k / 3) - 1;
    ivec2 px = clamp(middle + o, ivec2(0), size - 1);
    float there = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(px) + 0.5) / vec2(size), dsize), 0).x);
    vec2 away = abs(vec2(o) - f);
    vec2 b = mix(0.5 * pow2(1.5 - min(away, vec2(1.5))), 0.75 - away * away, step(away, vec2(0.5)));
    float w = b.x * b.y + 1e-3;
    w /= 1.0 + 64.0 * abs(there - depth) / min(there, depth);
    sum += w * texelFetch(texGas, px, 0);
    all += w;
  }
  return sum / all;
}

bool isSky(float dist) { return dist >= 0.5 * farPlane; }

// The nebulae's and clouds' part in what lies before the backdrop at `at`, from the texels round it that lie on the
// backdrop too.
vec4 detailAt(vec2 at) {
  ivec2 size = textureSize(texDetail, 0), dsize = textureSize(texDepth, 0);
  vec2 p = at * vec2(size) - 0.5;
  ivec2 low = ivec2(floor(p));
  vec2 f = p - vec2(low);
  vec4 sum = vec4(0.0);
  float all = 0.0;
  for (int k = 0; k < 4; ++k) {
    ivec2 o = ivec2(k % 2, k / 2);
    ivec2 px = clamp(low + o, ivec2(0), size - 1);
    float there = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(px) + 0.5) / vec2(size), dsize), 0).x);
    vec2 b = mix(1.0 - f, f, vec2(o));
    float w = (b.x * b.y + 1e-3) * (isSky(there) ? 1.0 : 1e-3);
    sum += w * texelFetch(texDetail, px, 0);
    all += w;
  }
  return sum / all;
}

// The way the screen's place `at` is looked through.
vec3 wayThrough(vec2 at) {
  return normalize(vec3((2.0 * at - 1.0) / vec2(mProj[0][0], mProj[1][1]), -1.0) * mat3(mView));
}

// The sky the way `d`, under what lies before the backdrop at the screen's place `at` (as light/composite).
vec3 skyThere(vec3 d, vec2 at) {
  vec3 sky = skyBrightness * linear(textureLod(envMap, d, skyLod(0.5)).rgb);
  sky = mix(sky, spaceBackdropHaze(d), spaceSkyHaze);
  vec2 cells = vec2(textureSize(texSky, 0)) / vec2(float(fogGridTilesX), float(fogGridTilesY));
  vec2 before = textureLod(texSky, fogGridAtlasUV(at, fogGridSlices - 1, cells), 0.0).xy;
  vec4 detail = fogBackdropDetail(detailAt(at), before, wayThrough(at));
  sky = sky * pow(vec3(max(detail.a, 1e-5)), vec3(0.75, 1.0, 1.32))
      + max(fogAt(at, fogGridFar).rgb + detail.rgb, vec3(0.0));
  return max(mix(vec3(dot(sky, vec3(0.2126, 0.7152, 0.0722))), sky, 1.25), vec3(0.0));
}

// Where the point `p` (camera-relative) is on the screen; z whether it is on it.
vec3 screenOf(vec3 p) {
  vec4 clip = mProj * (mView * vec4(p, 1.0));
  vec2 at = 0.5 + 0.5 * clip.xy / max(clip.w, 1e-9);
  return vec3(at, clip.w > 0.0 && at == clamp(at, 0.002, 0.998) ? 1.0 : 0.0);
}

// How far out of the opening's middle along `way` (across the eye's way to it) its edge is, in lengths of `way`.
float edgeAlong(vec3 way) {
  vec3 C = drawUser[0].xyz, z = drawUser[1].xyz;
  float c = dot(C, z), w = dot(way, z), rho = 1.06 * drawUser[3].y * drawUser[0].w;
  // Where it reaches past the eye there is no edge.
  float over = length(way * c - C * w) - rho * sign(c) * w;
  return over > 0.0 ? min(rho * abs(c) / over, kBentFar) : kBentFar;
}

// Whether the picture shows something at `at` that stands behind the opening.
bool standsBehind(vec2 at, float away) {
  float stands = sceneAt(at);
  return !isSky(stands) && stands > away && planeAt(wayThrough(at)).y < 0.5;
}

// What stands behind it as the picture shows it at `p`; a 0 where that is the sky alone. Off the screen the last place
// on the way from here is read. Where the tunnel or something before it hides it, what is seen here has to do.
vec4 standsAt(vec3 p, float away) {
  vec4 clip = mProj * (mView * vec4(p, 1.0));
  vec2 there = uv;
  if (clip.w > 0.0) {
    vec2 go = 0.5 + 0.5 * clip.xy / clip.w - uv;
    vec2 room = (mix(vec2(0.002), vec2(0.998), step(0.0, go)) - uv) / mix(vec2(1e-6), go, step(vec2(1e-6), abs(go)));
    there = uv + go * clamp(min(room.x, room.y), 0.0, 1.0);
    if (isSky(sceneAt(there))) return vec4(0.0);
  }
  if (!standsBehind(there, away)) there = uv;
  return standsBehind(there, away) ? vec4(texture(texScene, there).rgb, 1.0) : vec4(0.0);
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
  // The tunnel in it, or the mist behind it, stands in its plane.
  float deep = max(mWorldIT[0].x, 1.0);
  bool isMouth = plane.y > 0.5 && drawUser[6].z < 1.0 && abs(scene / (plane.x * deep) - 1.0) < 0.002;
  // A ship inside it is seen through its hole as the tunnel is.
  bool isIn = plane.y > 0.5 && deep > 1.0 && scene > plane.x * 1.002 && scene < plane.x * deep * 0.998;
  bool isPast = isMouth || (plane.y > 0.5 ? scene > plane.x * deep * 1.002 : scene > away);

  // The picture behind it, bent.
  vec3 bent = vec3(0.0), toC = C / max(away, 1e-9);
  // The way in shows through a hole with a torn edge, from close by and beside it too, where nothing is bent.
  float shown = 0.0;
  if (isMouth || isIn) {
    vec3 in_ = V * plane.x - C;
    vec3 x = drawUser[2].xyz;
    shown = mouthEdge(vec2(dot(in_, x), dot(in_, cross(z, x))) / (R * max(drawUser[3].y, 1e-3)));
    if (shown > 0.0) bent = skyThere(V, uv);
  }
  float E = drawUser[5].x, facing = dot(V, toC);
  // Without the picture bent, what isn't sky stays.
  bool bendsAll = drawUser[5].w > 0.5;
  if (E > 0.0 && facing > 0.05 && away > 0.2 * R && isPast && (bendsAll || isMouth || isSky(scene))) {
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
      // The tunnel hides what stands right behind the opening. The nearer to its edge, the less the picture is bent,
      // so that a planet goes on to the rim, with no kink, and nothing small is drawn out to a streak.
      vec3 way = (e1 * (q.x * thin) + e2 * q.y) * (R / max(r, 1e-3));
      // (From its side the disc is thinner than what it bends: no thin line of its own.)
      float edge = max(edgeAlong(way), 1.06 * drawUser[3].y);
      float least = kLeastSlope * max(r - edge, 0.0), past = r * (1.0 - back) - edge - least;
      float eased = edge + least + 0.5 * (past + sqrt(past * past + kEases * kEases));
      // The sky round one without a back goes with it: no bright place behind it becomes a ring.
      if (mWorldIT[1].x > 0.5) to = C + way * eased;
      if (isMouth) {
        // Rags whose place beside the opening leaves the screen fade: what stands behind them can't be known.
        vec4 clip = mProj * (mView * vec4(C + way * eased, 1.0));
        vec2 room = 1.0 - abs(clip.xy) / max(clip.w, 1e-9);
        shown *= clip.w > 0.0 ? smoothstep(0.0, 0.25, min(room.x, room.y)) : 0.0;
      }
      vec4 stands = bendsAll || isMouth ? standsAt(C + way * eased, away) : vec4(0.0);
      if (stands.a > 0.5) {
        bent = stands.rgb;
      } else {
        vec2 haze = uv;
        if (r < kHazeFrom) {
          vec3 clear = screenOf(C + way * kHazeFrom);
          if (clear.z > 0.5 && isSky(sceneAt(clear.xy))) haze = clear.xy;
        }
        bent = skyThere(normalize(to), haze);
      }
      // Turned too little to see further out: the picture itself, so its edge never shows.
      if (!isMouth) shown = 1.0 - smoothstep(0.8 * kBentFar, kBentFar, r);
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
    bool isFront = slant < 0.0 || mWorldIT[1].x > 0.5;
    vec3 mist = isFront ? mix(vec3(0.05, 0.07, 0.20), vec3(0.14, 0.17, 0.52), rho * rho) : vec3(0.02, 0.03, 0.08);
    bent = mix(bent * shown, mist, disc);
    shown = mix(shown, 1.0, disc);
    bent /= max(shown, 1e-4);
  }

  vec4 gas = gasHere(fogDepthOf(scene));
  outColor.rgb = mix(picture, mix(picture, bent, shown) * gas.a + gas.rgb, drawUser[6].w);
}
