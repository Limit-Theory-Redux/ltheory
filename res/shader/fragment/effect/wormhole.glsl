#include common
#include travel_palette
#include wormhole_sky

/* The crossing between star systems seen over the whole screen (`UI/HmGui/Pages/JumpTransit`, over
   `vertex/fullscreen_ndc`): a wormhole's throat ahead (include/wormhole_sky), growing as the ship
   closes in, the stars of the sky it came from bent round it and streaming past, dust rushing by the
   eye in the travel drive's colours. The crossing opens with a flash as the throat tears open, and
   the space round it rings: a wave runs outward that bends the stars' light as it passes; at its
   end the throat swallows the view until only the destination's sky is left. A soft shade behind the
   centre keeps the overlay's text readable over it. */

#group 2
layout(std140) uniform Params {
  vec4 wormTime;    // x: seconds since the jump; y: progress 0..1; z: the entry 0..1; w: the exit 0..1
  vec4 wormScreen;  // x, y: viewport size in pixels; z: the origin sky's seed; w: the destination's
  vec4 wormStar;    // rgb: the destination star's colour; w: its brightness
  vec4 wormShade;   // x: the shade's strength behind the text; y: its centre (uv, up from the bottom); z, w: its half size (uv)
};

in vec2 uv;

layout(location = 0) out vec4 outColor;

void main() {
  float t = wormTime.x;
  float progress = wormTime.y;
  float entry = wormTime.z;
  float leave = wormTime.w;
  float aspect = wormScreen.x / max(wormScreen.y, 1.0);

  // The eye: a 70 degree view along +z, swaying and bucking a little, more as the ship speeds up.
  vec2 c = (uv - 0.5) * 2.0 * vec2(aspect, 1.0);
  float tanHalf = 0.70;
  float shake = 0.004 + 0.012 * progress + 0.03 * leave;
  vec2 sway = vec2(sin(t * 0.37) * 0.035 + sin(t * 7.3) * shake, cos(t * 0.29) * 0.03 + sin(t * 9.1 + 1.0) * shake);
  vec3 d = normalize(vec3(c * tanHalf + sway, 1.0));
  // A slow roll round the axis.
  float roll = t * 0.05;
  d.xy = mat2(cos(roll), -sin(roll), sin(roll), cos(roll)) * d.xy;

  // The throat: torn open at the start, growing as the ship closes in, swallowing the view at the end.
  float open = smoothstep(0.0, 1.0, entry);
  float throat = (0.045 + 0.30 * pow(progress, 1.7)) * open + leave * leave * 3.2;
  float streak = 0.15 + 0.65 * progress + 0.6 * leave;
  float jitter = wsHash31(vec3(gl_FragCoord.xy, fract(t * 7.0) * 61.0));
  // The wave the opening sends out through space: no light of its own (empty space has nothing to
  // glow), it bends the stars' light as a lens does. They swing aside and back, bright where it
  // gathers them and dim where it spreads them, weaker the further it has run.
  float lens = 1.0;
  if (entry < 1.0) {
    const float WIDTH = 0.2;
    const float WAVES = 2.4;
    float theta = acos(clamp(d.z, -1.0, 1.0));
    float x = (theta - throat - open * 1.3) / WIDTH;
    float clear = smoothstep(throat, throat + 0.1, theta);
    float height = 0.1 * sqrt(1.0 - entry) * exp(-x * x) * clear;
    float bend = height * sin(x * WAVES);
    float slope = height * (WAVES * cos(x * WAVES) - 2.0 * x * sin(x * WAVES)) / WIDTH;
    // A star is a point: what the lens spreads its image over shows as brightness, not as size.
    float from = max(theta - bend, 0.0);
    lens = mix(1.0, theta / max(from, 0.25 * theta) / max(abs(1.0 - slope), 0.2), clear);
    d = wsDir(from, atan(d.y, d.x));
  }
  vec3 col = wormholeSky(d, throat, t, streak, wormScreen.zw, wormStar, jitter) * lens;

  // Dust rushing past the eye: thin streaks out from the middle, in the drive's colours.
  vec2 cp = (uv - 0.5) * vec2(aspect, 1.0);
  float r = max(length(cp), 1e-4);
  float a = atan(cp.y, cp.x);
  float z = 0.25 / r + t * (1.5 + 3.0 * progress);
  float cellA = a / TAU * 160.0;
  vec3 cell = vec3(floor(cellA), floor(z * 1.5), 0.0);
  float h = wsHash31(cell + wormScreen.z);
  float across = fract(cellA) - 0.5 - (wsHash31(cell + 3.1) - 0.5) * 0.5;
  float along = fract(z * 1.5);
  float tail = smoothstep(0.0, 0.05, along) * (1.0 - smoothstep(0.05, 0.9, along));
  float dust = step(0.9, h) * exp(-across * across * 300.0) * tail * smoothstep(0.08, 0.5, r);
  // Gone once the ship is through: the new sky comes out clean.
  col += travelColor(wsHash31(cell + 5.5)) * dust * (0.25 + 0.9 * progress) * 0.6 * (1.0 - leave);

  // The entry: a flash as the throat tears open, gone in a moment, brightest at the throat.
  col += vec3(0.7, 0.85, 1.3) * exp(-t * 5.5) * 5.0 * exp(-r * 4.5);

  // The shade behind the text, then the edges' vignette.
  vec2 sh = (uv - vec2(0.5, wormShade.y)) / max(wormShade.zw, vec2(1e-3));
  col *= 1.0 - wormShade.x * exp(-dot(sh, sh) * 1.6);
  col *= 1.0 - 0.4 * smoothstep(0.55, 1.15, r);

  // Tone-mapped for the screen.
  col = vec3(1.0) - exp(-col * 1.1);
  outColor = vec4(col, 1.0);
}
