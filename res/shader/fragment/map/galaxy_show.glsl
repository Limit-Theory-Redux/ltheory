#include common
#include math
#include dither
#include galaxy_params

/* The galaxy's picture (`fragment/map/galaxy`) laid over the map, over `vertex/fullscreen_ndc`: its light
   developed as an astronomer's photograph is, by an asinh of its brightness with its hue kept (Lupton et
   al. 2004), so that the core keeps its colour beside the faint rim; `gLens.w` is how much of it shows. The brighter it is, the
   less of what is under it shows: added to the map's own blue, the core would turn white. */

in vec2 uv;

layout(location = 0) out vec4 outColor;

#group 2
uniform sampler2D galaxyLight;

const float EXPOSURE = 1.15;
const float STRETCH = 5.0;

vec3 toDisplay(vec3 c) {
  return mix(12.92 * c, 1.055 * pow(max(c, vec3(1e-6)), vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

void main() {
  vec3 light = texture(galaxyLight, uv).rgb;
  float bright = dot(light, vec3(0.30, 0.45, 0.25));
  if (bright <= 1e-6 || gLens.w <= 0.0) discard;
  float x = STRETCH * EXPOSURE * bright;
  float shown = log(x + sqrt(x * x + 1.0)) / log(STRETCH + sqrt(STRETCH * STRETCH + 1.0));
  vec3 c = light * (shown / bright);
  // Brighter than the screen goes: towards white, not another hue.
  float over = max(max(c.r, max(c.g, c.b)), 1.0);
  c /= over;
  c += (1.0 - c) * clamp((over - 1.0) * 0.6, 0.0, 0.75);
  // Dark behind the mark, for it to stand out.
  if (gMark.z > 0.0) {
    vec2 size = vec2(textureSize(galaxyLight, 0));
    vec2 off = (uv - gMark.xy) * vec2(size.x / size.y, 1.0) / gMark.z;
    c *= 1.0 - 0.85 * exp(-pow4(length(off)));
  }
  c = toDisplay(c * gLens.w);
  float cover = max(c.r, max(c.g, c.b));
  outColor = vec4(max(c + (ditherAt(gl_FragCoord.xy) - 0.5) / 255.0, 0.0), clamp(cover, 0.0, 1.0));
}
