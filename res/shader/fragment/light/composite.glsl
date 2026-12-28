#include fragment
#include deferred
#include gamma
#include space_fog
#include fog


in vec3 worldOrigin;
in vec3 worldDir;

#group 2
layout(std140) uniform Params {
  vec4 occluders[8];  // the planets and moons nearest the eye: camera-relative centre, radius
  int occluderCount;
};

#group 3
uniform sampler2D texAlbedo;
uniform sampler2D texDepth;
uniform sampler2D texLighting;  // the light passes' radiance: each surface's albedo already lit
uniform sampler2D texDetail;    // light/fog_detail: the nebulae's detail (downsampled)
uniform sampler2D texSky;       // light/fog_integrate's outSky: the backdrop's terms

const float ambientLightingScale = 1;

// Whether camera-relative p lies on a planet or moon: its ground, sea or clouds, within their reach over its radius.
const float bodyReach = 1.05;

bool onBody(vec3 p) {
  for (int i = 0; i < occluderCount; i++) {
    if (distance(p, occluders[i].xyz) < occluders[i].w * bodyReach) return true;
  }
  return false;
}

void main() {
  vec3 albedo = texture(texAlbedo, uv).xyz;
  vec3 light = texture(texLighting, uv).xyz;
  float depth = texture(texDepth, uv).x;

  vec3 c = light;

  vec3 ambientColor = vec3(0.0025, 0.0025, 0.0025) * ambientLightingScale;
  vec3 ambientLighting = ambientColor * albedo;

  // The nebulae's detail (light/fog_detail) at this pixel: a joint bilateral
  // upsample over the 3x3 texels round it, each weighted by its distance (a tent
  // 1.5 texels out: soft enough to hide the texels, close enough to keep the
  // filaments; at 2 they blur) and by how close the depth it was marched to is to this pixel's, so a
  // silhouette takes neither the detail of what lies behind it nor lends its own.
  vec2 fsize = vec2(textureSize(texDetail, 0));
  ivec2 dsize = textureSize(texDepth, 0);
  vec2 fp = uv * fsize - 0.5;
  ivec2 f0 = ivec2(floor(fp + 0.5));
  vec2 ff = fp - vec2(f0);
  float dc = fogDepthOf(depth);
  vec4 detail = vec4(0.0);
  float wsum = 0.0;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      ivec2 f = clamp(f0 + ivec2(x, y), ivec2(0), ivec2(fsize) - 1);
      vec2 dxy = vec2(float(x), float(y)) - ff;
      float ws = (1.0 - abs(dxy.x) / 1.5) * (1.0 - abs(dxy.y) / 1.5);
      float dt = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(f) + 0.5) / fsize, dsize), 0).x);
      float wd = 1.0 / (1.0 + 64.0 * abs(dt - dc) / min(dt, dc));
      float w = ws * wd + 1e-6 * ws;
      detail += w * texelFetch(texDetail, f, 0);
      wsum += w;
    }
  }
  detail /= max(wsum, 1e-8);

  // Through the space fog (include/fog: the froxel grid at this pixel's depth),
  // with the nebulae's detail.
  if (depth > 0.0 && depth < 0.5 * farPlane) {
    vec4 fog = fogAt(uv, depth);
    if (onBody(worldOrigin + depth * normalize(worldDir))) fog = spaceBodyFog(fog, depth);
    c = max(c * fog.a * detail.a + fog.rgb + detail.rgb, vec3(0.0));
  } else {
    // The backdrop is the nebula itself: the haze softens it (spaceSkyHaze)
    // instead of hiding it; the clouds and storms in front of it hide it, and
    // everything adds its light (fogBackdropDetail takes the haze's nebula colour
    // back out of it, at the pixel itself: between two rocks no texel of the detail
    // may lie on the backdrop, and left in, that colour would light up the gap).
    vec3 V = normalize(worldDir);
    vec2 cells = vec2(textureSize(texSky, 0)) / vec2(float(fogGridTilesX), float(fogGridTilesY));
    detail = fogBackdropDetail(detail, textureLod(texSky, fogGridAtlasUV(uv, fogGridSlices - 1, cells), 0.0).xy, V);
    vec4 fog = fogAt(uv, fogGridFar);
    if (depth > 0.0) c = mix(c, spaceBackdropHaze(V), spaceSkyHaze);
    // What is not haze in front of it is dust, which lets red light through more than blue
    // (include/dust_cloud's `dustStops`): the stars redden behind it before they go out
    vec3 through = pow(vec3(max(detail.a, 1e-5)), vec3(0.75, 1.0, 1.32));
    c = c * through + max(fog.rgb + detail.rgb, vec3(0.0));
  }

  // A mild saturation grade: the scene in the nebula's colour, deeper.
  float lumC = dot(c, vec3(0.2126, 0.7152, 0.0722));
  c = max(mix(vec3(lumC), c, 1.25), vec3(0.0));

  c += ambientLighting;

  outColor = vec4(c, 1.0);
}
