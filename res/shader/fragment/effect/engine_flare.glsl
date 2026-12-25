#include fragment
#include math

// A nozzle's lens flare: a soft round glow and a thin level streak through it, as a camera's lens gives a
// bright light in the picture, both gone at the quad's edge. Drawn additively.

// The point against the nozzle, in glow radii.
in vec2 vAt;
// Its colour times its brightness, the streak's half length in glow radii.
flat in vec4 vFlare;

void main() {
  float r = length(vAt);
  float glow = pow3(max(1.0 - r, 0.0)) * 0.6;
  float along = max(1.0 - abs(vAt.x) / vFlare.w, 0.0);
  float streak = exp(-abs(vAt.y) * mix(60.0, 22.0, along)) * pow3(along) * (1.0 - smoothstep(0.7, 1.0, abs(vAt.y)));
  outColor = vec4(vFlare.rgb * (glow + streak * 0.7), 0.0);
}
