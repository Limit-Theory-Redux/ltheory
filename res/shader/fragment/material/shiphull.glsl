#include fragment
#include deferred
#include gamma
#include texturing
#include color
#include math
#include noise
#include draw_block

// A generated ship's hull, procedural over the metal texture (material type `ShipHull`):
//   * plating: staggered plates, each a little lighter or darker, with dark, rougher seams between
//     them: the hull reads as built from panels;
//   * paint: the style's hull colour over the metal, accent pinstripes along the back and bands;
//   * windows: rows of panes along the main body's sides, the cue that gives a ship its scale: runs
//     of them lit (emissive: no shading), the others dark glass; or round glowing pores on a grown hull;
//   * bridge: long window bands, deck over deck, on the faces of the parts tagged as a bridge;
//   * canopy: dark, glossy glass on the parts tagged as a canopy;
//   * engines: faces at the tail that look back glow (emissive).
// Sizes are in metres: the mesh is drawn at `scale` game units and a game unit is 10 km, so a detail
// keeps its size on a small hull and a large one. Positions are the mesh's: radius about 1, nose at
// -z, tail at +z. The first texture coordinate is the hull's occlusion (scaled by its albedo), as for
// metal; the second tags parts (3 the main body, 1 bridge, 2 canopy, 0 anything else).

#define scale (drawScale.x)
#define TAG_BRIDGE 1.0
#define TAG_CANOPY 2.0
#define TAG_BODY 3.0

#group 1
layout(std140) uniform MaterialParams {
  vec4 hullColor;    // rgb paint, w how much of it over the metal
  vec4 accentColor;  // rgb, w marking width (m; 0 none)
  vec4 panel;        // x plate size (m), y seam width (m), z tone variation, w seed
  vec4 windows;      // x spacing (m), y how many runs are lit (0..1), z decks with windows, w 1 panes, 2 pores
  vec4 glowColor;    // rgb, w intensity (windows)
  vec4 engine;       // rgb glow, w from where along z (tail side) faces glow
  vec4 features;     // x bridge window bands (0 off), y canopy glass (0 off)
};
uniform sampler2D texDiffuse;
uniform sampler2D texNormal;
uniform sampler2D texSpec;

// The plating's 2D coordinates on a face: the two axes across its normal (`t`, `b` in mesh space).
vec2 faceCoords(vec3 p, vec3 n, out vec3 t, out vec3 b) {
  vec3 a = abs(n);
  if (a.y >= a.x && a.y >= a.z) { t = vec3(1, 0, 0); b = vec3(0, 0, 1); return p.xz; }
  if (a.x >= a.z) { t = vec3(0, 0, 1); b = vec3(0, 1, 0); return p.zy; }
  t = vec3(1, 0, 0); b = vec3(0, 1, 0);
  return p.xy;
}

void main() {
  vec3 N = normalize(normal);
  // The normal in the mesh's own space (the world normal is mWorldIT's; back through mWorld's
  // transpose): faces, sides and the tail are told apart in the mesh's frame, as positions are.
  vec3 Nm = normalize((transpose(mWorld) * vec4(N, 0.0)).xyz);
  vec3 uvw = sqrt(scale / 16.0) * abs(vertPos.xyz);
  vec3 diff = linear(texture(texDiffuse, triplanarCoords(uvw)).xyz);
  float gloss = 1.0 - texture(texSpec, triplanarCoords(uvw)).x;
  // Mesh units per metre.
  float metre = 1.0 / max(scale * 1.0e4, 1e-3);
  float tag = uv.y;

  // Paint over the metal: the paint's colour, still showing the metal's wear (relative to the
  // metal's brightness: the albedo is scaled up a lot below).
  float wear = 1.4 * dot(diff, vec3(0.3, 0.6, 0.1));
  diff = mix(diff, hullColor.xyz * wear, hullColor.w);
  // Paint is satin, not polished: broad flat sides would mirror the key light.
  gloss = mix(gloss, max(gloss, 0.55), hullColor.w);

  // Plating: staggered rows, a tone a plate, seams between. Seams fade out where a plate is only a
  // few pixels across (they would shimmer).
  vec3 T, B;
  vec2 fc = faceCoords(vertPos.xyz, Nm, T, B) / max(panel.x * metre, 1e-6);
  float row = floor(fc.y);
  fc.x += 0.5 * mod(row, 2.0) + noise(row + panel.w) * 0.3;
  vec2 cell = floor(fc);
  vec2 f = fract(fc);
  float edge = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y));
  float seamWidth = panel.y / max(panel.x, 1e-3);
  float seam = 1.0 - smoothstep(0.0, max(seamWidth, fwidth(edge)), edge);
  float detail = 1.0 - smoothstep(0.08, 0.3, length(fwidth(fc)));
  seam *= detail;
  // Relief: the seams are grooves (the normal turns into them) and each plate sits a little askew,
  // so neighbouring plates catch the light differently. (Mesh-space normal: `T`, `B` are the face's
  // plating axes, and the mesh normal is turned the same way, close enough for small tilts.)
  {
    vec2 toEdge = f - 0.5;
    vec2 groove = abs(toEdge.x) > abs(toEdge.y) ? vec2(sign(toEdge.x), 0.0) : vec2(0.0, sign(toEdge.y));
    vec2 askew = (vec2(noise(cell + panel.w + 3.1), noise(cell + panel.w + 7.7)) - 0.5) * 0.06;
    vec2 tilt = (groove * seam * 0.6 + askew * (1.0 - seam)) * detail;
    vec3 Tw = normalize((mWorld * vec4(T, 0.0)).xyz);
    vec3 Bw = normalize((mWorld * vec4(B, 0.0)).xyz);
    N = normalize(N + Tw * tilt.x + Bw * tilt.y);
  }
  float tone = 1.0 + panel.z * (noise(cell + panel.w) - 0.5);
  diff *= tone * mix(1.0, 0.35, seam);
  gloss = mix(gloss, 0.9, seam);

  // Accent markings: a pair of pinstripes along the back, a band behind the nose and one before
  // the tail (painted: shaded like the hull).
  if (accentColor.w > 0.0 && (tag < 0.5 || abs(tag - TAG_BODY) < 0.5)) {
    float ax = abs(vertPos.x) / metre;
    float w = accentColor.w;
    float pin = Nm.y > 0.35 ? step(1.5, ax) * step(ax, 1.5 + w) : 0.0;
    float bandW = 2.0 * w * metre;
    float band = step(-0.72, vertPos.z) * step(vertPos.z, -0.72 + bandW)
               + step(0.56, vertPos.z) * step(vertPos.z, 0.56 + bandW);
    float mark = min(pin + band, 1.0) * (1.0 - seam);
    diff = mix(diff, accentColor.xyz * wear, mark * 0.9);
  }

  // Canopy: dark tinted glass, smooth, with frame ribs across it.
  if (features.y > 0.5 && abs(tag - TAG_CANOPY) < 0.5) {
    float rib = step(fract(vertPos.z / (1.2 * metre)), 0.08);
    diff = mix(vec3(0.015, 0.025, 0.035), diff * 0.5, rib);
    gloss = mix(0.04, gloss, rib);
  }

  // Windows: rows of small panes along the main body's sides, lit in runs (a deck's stretch lit, the
  // next dark); the unlit ones are dark glass.
  bool lit = false;
  if (windows.w > 0.5 && abs(tag - TAG_BODY) < 0.5 && abs(Nm.x) > 0.6) {
    float cellSize = windows.x * metre;
    // Decks 3.5 m apart, centred on the hull's middle; `windows.z` of them have windows.
    vec2 wc = vec2(vertPos.z / cellSize, vertPos.y / (3.5 * metre) + 0.5 * mod(windows.z, 2.0));
    vec2 wcell = floor(wc);
    vec2 wf = fract(wc);
    // Runs of 6 panes; some runs are blank (bulkheads, machinery).
    float run = floor(wcell.x / 6.0);
    float runSeed = noise(vec2(run, wcell.y) + panel.w * 1.7 + sign(vertPos.x));
    float onDeck = step(abs(wcell.y + 0.5 * (1.0 - mod(windows.z, 2.0))), 0.5 * windows.z - 0.25);
    // `windows.w` 2: round pores (a grown hull's glowing vents) instead of panes.
    float pane = windows.w > 1.5
      ? step(length((wf - 0.5) * vec2(1.0, 1.6)), 0.22)
      : step(0.25, wf.x) * step(wf.x, 0.75) * step(0.42, wf.y) * step(wf.y, 0.58);
    pane *= onDeck * step(0.3, runSeed);
    if (pane * (1.0 - seam) > 0.5) {
      lit = fract(runSeed * 7.13) < windows.y;
      diff = vec3(0.01, 0.015, 0.02);
      gloss = 0.05;
    }
  }

  vec3 c = diff;
  c *= 3.0 * radians(360.0);
  c *= uv.x;

  float material = Material_Metal;
  if (lit) {
    c = glowColor.xyz * glowColor.w;
    material = Material_NoShade;
  }

  // Bridge: its glazed band (a part of its own) lit along its sides and front, split by thin mullions.
  if (features.x > 0.5 && abs(tag - TAG_BRIDGE) < 0.5 && abs(Nm.y) < 0.6) {
    float across = abs(Nm.x) > abs(Nm.z) ? vertPos.z : vertPos.x;
    float mullion = step(fract(across / (2.0 * metre)), 0.1);
    if (mullion < 0.5) {
      c = glowColor.xyz * glowColor.w * 0.6;
      material = Material_NoShade;
    }
  }

  // Engines: tail faces looking back glow.
  if (engine.w > 0.0 && Nm.z > 0.8 && vertPos.z > engine.w) {
    c = engine.xyz * 6.0;
    material = Material_NoShade;
  }

  FRAGMENT_CORRECT_DEPTH;

  setAlbedo(c);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(gloss);
  setMaterial(material);
}
