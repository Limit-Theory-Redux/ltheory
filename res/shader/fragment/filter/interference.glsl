#include filter
#include math
#include noise

// Sensor interference inside an ion storm (RenderCoreSystem:interference), on
// the finished picture with the HUD in it: rows torn sideways in bands that
// crawl down the screen, the colours split, static snow, a rolling scanline
// shimmer, and the lightning's flash washing over it all. `strength` 0 leaves
// the picture as it is.
#group 2
layout(std140) uniform Params {
    float strength;  // 0..1
    float flash;     // 0..1, the lightning's flash
    float time;      // seconds (wrapped)
    float aspect;    // screen width / height
};

void main() {
  float s = strength;
  // Bands of torn rows: a coarse band pattern that crawls down, only some of it torn at a time.
  float band = smoothNoise(vec2(uv.y * 18.0 - time * 3.0, floor(time * 9.0)));
  float torn = smoothstep(1.0 - 0.45 * s, 1.0, band);
  float shift = (smoothNoise(vec2(uv.y * 160.0, floor(time * 24.0))) - 0.5) * 0.06 * s * torn;
  // Now and then the whole picture jumps a little.
  float jolt = step(0.985 - 0.04 * s, noise(vec2(floor(time * 12.0), 3.7))) * (noise(vec2(floor(time * 12.0), 9.1)) - 0.5) * 0.02 * s;
  vec2 p = uv + vec2(shift + jolt, 0.0);

  // The colours split along the tear.
  float split = (0.002 + 0.01 * torn) * s;
  vec3 c;
  c.r = texture(src, p + vec2(split, 0.0)).r;
  c.g = texture(src, p).g;
  c.b = texture(src, p - vec2(split, 0.0)).b;

  // Static snow, thicker in the torn rows.
  float snow = noise(vec2(floor(uv.x * 640.0 * aspect), floor(uv.y * 360.0)) + fract(time * 37.0) * 91.0);
  float snowAmount = s * (0.06 + 0.25 * torn);
  c = mix(c, vec3(snow), snowAmount * step(0.5, snow) * snow);

  // A rolling scanline shimmer and a dip where the signal drops.
  float scan = 0.94 + 0.06 * sin(uv.y * 900.0 + time * 40.0);
  float roll = 1.0 - 0.25 * s * smoothstep(0.0, 0.04, abs(fract(uv.y - time * 0.35) - 0.5) - 0.46);
  c *= mix(1.0, scan * roll, s);

  // The lightning: a cold wash over the picture, brightest at the top.
  c += vec3(0.55, 0.65, 1.0) * flash * (0.12 + 0.1 * uv.y);

  outColor = vec4(c, 1.0);
}
