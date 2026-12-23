#include fragment
#include math
#include color

// What an anamorphic lens draws out into a streak: the light of small, very bright sources (an engine, a
// hit, a star), at a quarter of the frame's size. A large bright surface (a lit hull, a planet, a cloud of
// fire) has bright surroundings all round it and gives none: spread over the frame it would be a haze.
#group 2
layout(std140) uniform Params {
  vec2 size;        // the frame's, pixels
  float exposure;   // the tone curve's
  float threshold;  // the exposed luminance a streak starts at
  float most;       // the most exposed light a pixel gives
};
#group 3
uniform sampler2D src;

float exposed(vec2 at) { return lum(texture(src, at).xyz) * exposure; }

void main() {
  vec2 d = 1.0 / size;
  vec3 c = 0.25 * (max(texture(src, uv + vec2(-d.x, -d.y)).xyz, vec3(0.0)) +
                   max(texture(src, uv + vec2( d.x, -d.y)).xyz, vec3(0.0)) +
                   max(texture(src, uv + vec2(-d.x,  d.y)).xyz, vec3(0.0)) +
                   max(texture(src, uv + vec2( d.x,  d.y)).xyz, vec3(0.0)));
  float l = lum(c) * exposure;
  if (!(l > threshold)) { outColor = vec4(0.0, 0.0, 0.0, 1.0); return; }

  // How much of what lies round it, in two rings, is as bright
  float share = 0.0;
  vec2 ring = vec2(size.y / size.x, 1.0);
  for (int i = 0; i < 8; ++i) {
    float a = (float(i) + 0.5) * PI / 4.0;
    vec2 e = vec2(cos(a), sin(a)) * ring;
    share += smoothstep(0.5 * threshold, threshold, exposed(uv + 0.035 * e))
           + smoothstep(0.5 * threshold, threshold, exposed(uv + 0.090 * e));
  }
  float alone = 1.0 - smoothstep(0.25, 0.75, share / 16.0);

  // Only from the middle of a tall light, so its streak is a line and not a bar: how far off the middle of
  // the light above and below it this pixel lies
  float sum = l, lean = 0.0;
  for (int i = 1; i <= 5; ++i) {
    float h = 0.006 * float(i);
    float above = max(exposed(uv + vec2(0.0, h)) - 0.5 * threshold, 0.0);
    float below = max(exposed(uv - vec2(0.0, h)) - 0.5 * threshold, 0.0);
    sum += above + below;
    lean += h * (above - below);
  }
  lean /= sum * 0.0032;
  alone *= exp(-lean * lean);

  float light = l - threshold;
  light = most * light / (light + most);
  outColor = vec4(c / l * light * alone, 1.0);
}
