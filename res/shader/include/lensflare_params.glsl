#group 2
layout(std140) uniform Params {
  vec2 lightPos;      // uv, y down
  vec2 screenSize;    // pixels
  vec3 lightColor;    // linear
  float intensity;    // 0..~2
  vec3 streakColor;   // the streak's far from the light, linear
  float ghosts;       // 0..1
  float halo;         // 0..1 the arc
  float streak;       // 0..1 the streak's length and brightness
  float spikes;       // 0..1 the starburst
  float size;         // the light's apparent radius, screen heights
  float veil;         // 0..1
  float streakLight;  // the streak's own `intensity`
  float behind;       // 1 for a light beyond the clouds in `cloudScreen`
  float depthTest;    // 1 to hide it by the scene's depth
  vec2 depthAt;       // the light in the scene's depth, uv y up (before any lens projection)
  float depthRadius;  // its disc's radius there, screen heights
  float depthLimit;   // what the scene has nearer to the eye than this hides it
  float visible;      // the share of its disc its planets and moons leave, in `intensity` already
  float glowWidth;    // where its glow is down to half, screen heights (a small light's)
};
