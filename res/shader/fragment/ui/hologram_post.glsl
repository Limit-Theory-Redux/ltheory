#include fragment

/* The HUD's holograms, second pass (`Render/Hologram.lua`): the faces and
   edges `ui/hologram` drew, with a soft glow, scan lines and a little grain.
   A hit adds a burst: bands slip sideways, the colours split and some bands
   drop out. The light is tone-mapped (bright spots go toward white) and comes
   out over transparency: the colour at full strength, its brightness as
   alpha, so drawn alpha-blended it adds to what is behind it. The first pass
   is read with uv.y turned over: read as it is, the texture would show
   upside down where it is drawn (`Gui:image`); turned over, it shows the way
   its view and `Hologram:project` have it (a ship nose up). */

#group 2
layout(std140) uniform Params {
  vec4 postSize; // xy: the texture's size in pixels, z: texture pixels per HUD pixel, w: time
  vec4 postLook; // x: the burst, y: the flash, z: the brightness
};

#group 3
uniform sampler2D src;

float h21(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

vec3 glowAt(vec2 at) {
  vec3 c = texture(src, at).rgb;
  vec2 px = postSize.z / postSize.xy;
  vec3 g1 = vec3(0.0);
  vec3 g2 = vec3(0.0);
  for (int i = 0; i < 8; i++) {
    float a = float(i) * 0.7853982 + 0.39;
    vec2 o = vec2(cos(a), sin(a));
    g1 += texture(src, at + o * px * 2.2).rgb;
    g2 += texture(src, at + o * px * 5.5).rgb;
  }
  return c + g1 * (0.6 / 8.0) + g2 * (0.45 / 8.0);
}

void main() {
  float px = postSize.z;
  float time = postSize.w;
  float d = clamp(postLook.x, 0.0, 1.0);
  float band = floor(gl_FragCoord.y / (5.0 * px));
  float tick = floor(time * 13.0);
  float r = h21(vec2(band, tick));
  float shift = step(r, d * 0.32) * (h21(vec2(band, tick + 11.0)) - 0.5) * (0.015 + 0.09 * d);
  float drop = 1.0 - step(r, d * 0.11) * 0.85;
  float ca = d * 0.007;
  vec2 at = vec2(uv.x, 1.0 - uv.y);
  vec3 c = vec3(glowAt(at + vec2(shift + ca, 0.0)).r,
                glowAt(at + vec2(shift, 0.0)).g,
                glowAt(at + vec2(shift - ca, 0.0)).b);
  float period = 3.0 * px;
  float scan = 1.0 - smoothstep(1.6, 3.2, period) * 0.38 * (0.5 + 0.5 * cos(6.2831853 * gl_FragCoord.y / period));
  float flicker = 1.0 - d * 0.5 * step(0.94 - d * 0.35, h21(vec2(tick, 5.0)));
  float grain = 0.9 + 0.1 * h21(gl_FragCoord.xy + fract(time * 7.0) * 113.0);
  c *= scan * flicker * drop * grain * postLook.z * (1.0 + postLook.y);
  float m = max(max(c.r, c.g), c.b);
  float lit = 1.0 - exp(-1.6 * m);
  vec3 hue = m > 0.0 ? c * (lit / m) : c;
  vec3 light = mix(hue, vec3(lit), 0.1 * smoothstep(0.8, 2.5, m));
  float alpha = max(max(light.r, light.g), light.b);
  outColor = alpha > 1e-4 ? vec4(light / alpha, alpha) : vec4(0.0);
}
