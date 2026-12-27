#include fragment
#include deferred
#include gamma
#include texturing
#include color
#include math
#include noise
#include draw_block
#include fade
#include hull_cut

// A generated ship's hull, procedural over the metal texture (material type `ShipHull`):
//   * plating: staggered plates of mixed sizes and shapes (some split, some joined into L and T shapes
//     and strips) or hexagonal scales, each a little lighter or darker and set a little askew, grooved
//     seams between them with grime along them: the hull reads as built from panels;
//   * paint: the style's hull colour over the metal, accent pinstripes along the back and bands;
//   * wear: rust gathering at seams and running down in streaks, and fine
//     scratches through the paint to the bare metal;
//   * windows: rows of panes along the main body's sides, the cue that gives a ship its scale: runs
//     of them lit (emissive: no shading), the others dark glass; or round glowing pores on a grown hull;
//   * bridge: long window bands, deck over deck, on the faces of the parts tagged as a bridge;
//   * canopy: dark, glossy glass on the parts tagged as a canopy;
//   * engines: down each nozzle a hot throat in the drive's colour, its bell's wall glowing dull red as it
//     warms, its rim dark metal (`nozzleGlow`); brighter with the thrust, cold with the drives off
//     (per draw: drawUser[4].x how hard they burn, .y how hot the bells are, 0..1);
//   * burnt out (a wreck's hulk, per draw: drawUser[0].x 1, .y seconds since): sooted all over,
//     charred black in patches gathering at the seams, embers in a few hot zones (seam fragments and
//     cracks in the char) that flicker and cool over half a minute; windows dark, engines cold.
//   * hull damage (per draw: drawUser[1].x damage 0..1, .y seconds since the last hit, .z its seed):
//     scorch patches that spread as the damage grows; past a third of it, breaches open in the
//     worst of them, dark holes with rims glowing hot, brighter for a moment after each hit; windows
//     in a breach go dark.
//   * cut faces (tag 7, where a broken hull was cut into pieces): the hull's insides, decks and
//     girders, dark, glowing white-hot along the break and cooling like embers (burnt age).
//   * livery: a second paint colour in its style's pattern. On modelled hulls, stations too, a faction's paint
//     scheme (`paintScheme`); on others countershading (the upper half), splinter (straight-edged
//     patches), dazzle (bands turning from patch to patch) or mottle.
//   * age and upkeep (per draw: drawUser[2].x age 0..1, .y upkeep 0..1, .z its seed): what the
//     years left on it and what was mended. Left unmended: paint faded and chalky on the upper side,
//     chipped to the bare metal along plate edges, eroded and pitted on the faces looking forward,
//     sooted and heat-tinted toward the engines, rust and grime, fewer windows lit. Mended: plates
//     replaced, in fresh paint or bare primer, a patchwork. Large, faint patches of tone on every
//     hull, the newest too: no hull is one even colour. A turret (drawUser[2].w 1) wears as its ship,
//     its muzzles sooted and heat-tinted in place of the engines.
//   * the cut at an opening it flies through (per draw: drawUser[5], drawUser[6], include/hull_cut).
//   * emitters (per draw: drawUser[3] rgb, w brightness): a laser turret's inlays glow in its beam's
//     colour (emissive), one look tinted per laser.
// Sizes are in metres: the mesh is drawn at `scale` game units and a game unit is 10 km, so a detail
// keeps its size on a small hull and a large one. Positions are the mesh's: radius about 1, nose at
// -z, tail at +z. The first texture coordinate is the hull's occlusion (scaled by its albedo), as for
// metal; the second tags parts (3 the main body, 1 bridge, 2 canopy, 4 inlay, 5 engine, 0 anything else).

#define scale (drawScale.x)
// The metal texture's mean luminance (res/tex2d/metal/01_d, linear)
#define METAL_MEAN 0.083
// The metres one tile of the metal texture covers: its plates about a metre across, its rivets a few
// centimetres (on a station, as much larger as its details are drawn)
#define METAL_TILE_M 3.0
// How much of the metal texture's own variation shows through the paint: at its true size its plates
// are smaller than the hull's, and in full they would read as a second, busier plating
#define METAL_WEAR 0.4
// A paint's colour as the albedo it ends up: 1 over the output's scale (3 x 2 pi) and the default
// hull `albedo` the occlusion channel carries (0.15)
#define PAINT_SCALE 0.354
// The default hull `albedo` the occlusion channel carries: a face nothing shades holds this
#define HULL_ALBEDO 0.15
#define TAG_BRIDGE 1.0
#define TAG_CANOPY 2.0
#define TAG_BODY 3.0
#define TAG_INLAY 4.0
#define TAG_ENGINE 5.0
// How far a nozzle's faces lean toward its axis at its rim (`HullBuilder:nozzle`): what tells a pixel's place in it.
#define NOZZLE_LEAN 1.2
#define TAG_CUT 7.0
// A light (a station's, a base's): 8 plus a twentieth per pattern, 0..9 (`navLight`).
#define TAG_LIGHT 8.0
// Faces whose plating is modelled (`HullBuilder.Fitted`): this and a tone in steps of 0.05: 0 paint, 1 dark
// structure, 2 light plating, 3 dark panels, 4 a black recess, 5 the accent colour, 6 a window, 7 a light line,
// 8 a lit run of windows seen from far (as bright as its panes are together). 10 more: the same tone on a far level,
// whose plates are not modelled but drawn here.
#define TAG_FITTED 9.0
// How large their fine seams are drawn, in the ships' plates.
#define FITTED_SCALE 1.6
// How many of a wound's units a hull's radius has at most.
#define WOUNDS 70.0

#group 1
layout(std140) uniform MaterialParams {
  vec4 hullColor;    // rgb paint, w how much of it over the metal
  vec4 accentColor;  // rgb, w marking width (m; 0 none)
  vec4 panel;        // x plate size (m), y seam width (m), z tone variation, w seed
  vec4 windows;      // x spacing (m), y how many runs are lit (0..1), z decks with windows, w 1 panes, 2 pores
  vec4 glowColor;    // rgb, w intensity (windows)
  vec4 engine;       // rgb glow, w intensity
  vec4 features;     // x bridge window bands (0 off), y canopy glass (0 off), z weathering, w scratches (0..1)
  vec4 pattern;      // x plating: 0 plates, 1 hexagons; y share of plate seams left out (joined plates);
                     // z detail scale: plates and metal drawn that many times larger (0 or 1: true size), and
                     //   a ship's windows and decks (a station's keep their true size);
                     // w window layout: 0 a ship's (decks across its sides), 1 a station's (decks stacked
                     // along its axis, z, panes round every side), -1 a gate's (a ship's; its paint goes
                     // round its ring)
  vec4 livery;       // x pattern: 0 none, 1 countershading, 2 splinter, 3 dazzle, 4 mottle (a modelled hull's:
                     //   `paintScheme`); y its size (m, not a modelled hull's);
                     // z how much of the second colour shows (0..1)
  vec4 liveryColor;  // rgb the livery's second colour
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

// Value noise with a smooth fade (no grid creases), and four octaves of it.
float hullNoise(vec3 x) {
  vec3 f = floor(x), i = fract(x);
  i = i * i * (3.0 - 2.0 * i);
  return mix(mix(mix(noise(f), noise(f + vec3(1, 0, 0)), i.x),
                 mix(noise(f + vec3(0, 1, 0)), noise(f + vec3(1, 1, 0)), i.x), i.y),
             mix(mix(noise(f + vec3(0, 0, 1)), noise(f + vec3(1, 0, 1)), i.x),
                 mix(noise(f + vec3(0, 1, 1)), noise(f + vec3(1, 1, 1)), i.x), i.y), i.z);
}
float hullFbm(vec3 p) {
  float sum = 0.0, amp = 0.5;
  for (int k = 0; k < 4; k++) { sum += amp * hullNoise(p); p = p * 2.03 + 17.0; amp *= 0.5; }
  return sum / 0.9375;
}

// A light's glow by its pattern (0..9), on the shaders' time: 0, 4 and 5 steady in the hull's glow
// colour; 1 a bright, warm white work light (floodlights over a mine's works); 2 a dim steady red and
// 3 a dim steady amber (a hideout's few lamps); 6 a red beacon and 7 an amber one, each lit 0.6 s of
// every 2 s (7 a second later); 8 a white strobe, a double flash every 1.5 s; 9 a steady green (a
// docking bay's guide). Unlit, a light keeps a glint of its colour. Every period divides the hour the
// time wraps at.
vec3 navLight(float pattern, vec3 glow) {
  float t = shaderTime;
  if (pattern > 0.5 && pattern < 1.5) return vec3(9.0, 8.4, 7.0);
  if (pattern > 1.5 && pattern < 2.5) return vec3(1.3, 0.09, 0.05);
  if (pattern > 2.5 && pattern < 3.5) return vec3(1.2, 0.5, 0.08);
  if (pattern < 5.5) return glow;
  if (pattern < 7.5) {
    float on = step(fract((t + (pattern - 6.0)) / 2.0), 0.3);
    vec3 color = pattern < 6.5 ? vec3(6.0, 0.25, 0.15) : vec3(5.0, 2.2, 0.3);
    return color * mix(0.04, 1.0, on);
  }
  if (pattern < 8.5) {
    float p = fract(t / 1.5) * 1.5;
    float on = step(p, 0.06) + step(0.2, p) * step(p, 0.26);
    return vec3(12.0, 12.0, 13.0) * mix(0.03, 1.0, on);
  }
  return vec3(0.3, 4.0, 1.0);
}

// The livery's patterns (`liveryMask`), at `pm` (metres): splinter, dazzle, mottle. They are 3D, so
// they run on across the hull's faces.
float liveryPattern(vec3 pm, float kind, float size) {
  if (kind < 2.5) {
    // Splinter: straight-edged patches. In each block three random planes cut across it, the colour
    // turning at each, so the cuts meet at sharp angles.
    float block = size * 3.0;
    vec3 c = floor(pm / block);
    vec3 mid = (c + 0.5) * block;
    float m = 0.0;
    for (int i = 0; i < 3; i++) {
      float k = float(i) * 13.7 + panel.w;
      vec3 d = normalize(vec3(noise(c + k), noise(c + k + 1.7), noise(c + k + 4.1)) - 0.5 + 1e-3);
      float o = (noise(c + k + 9.2) - 0.5) * block * 0.6;
      m += step(o, dot(pm - mid, d));
    }
    return mod(m, 2.0);
  }
  if (kind < 3.5) {
    // Dazzle: bands, their direction turning from one large patch to the next.
    vec3 c = floor(pm / (size * 4.0));
    vec3 dir = normalize(vec3(noise(c + panel.w) - 0.5, noise(c + panel.w + 5.1) - 0.5,
                              noise(c + panel.w + 9.7) - 0.5) + 1e-3);
    return step(0.5, fract(dot(pm, dir) / size));
  }
  // Mottle: soft-edged blotches.
  return smoothstep(0.47, 0.53, hullFbm(pm / size + panel.w));
}

// A faction's paint on a modelled hull (`livery.x`), over the hull as a whole and the same on both its sides, at
// `p` (mesh units: the hull about 1 in radius): what its ships and its stations are known by from afar.
//   1 sections: stretches along the hull painted across, a narrow band beside each;
//   2 stripe:   its foremost end, and a stripe with a thin line either side along its middle;
//   3 slashes:  swept bands pointing forward, a narrow one behind each broad one;
//   4 belly:    its lower side and what reaches far out, the edge broken into blotches.
float paintScheme(vec3 p, float kind) {
  // A station has no nose: its paint is laid out from its middle to its ends, however it lies, and its axis is up.
  bool station = pattern.w > 0.5;
  float along = station ? length(p) * 2.0 - 1.0 : p.z;
  // A gate's goes round its ring, from its top down either side.
  if (pattern.w < -0.5) along = abs(atan(p.x, p.y)) / 1.5708 - 1.0;
  p = station ? vec3(length(p.xy), p.z, p.y) : vec3(abs(p.x), p.yz);
  if (kind < 1.5) {
    float at = (along + 1.0) / 0.52 + 0.7 * noise(vec2(panel.w, 3.3));
    float width = 0.16 + 0.26 * noise(vec2(floor(at), panel.w + 1.9));
    float f = fract(at);
    float soft = max(fwidth(along) / 0.52, 1e-4);
    return max(1.0 - smoothstep(width - soft, width + soft, f),
               1.0 - smoothstep(0.0, soft, abs(f - width - 0.07) - 0.022));
  }
  if (kind < 2.5) {
    float soft = max(fwidth(along), 1e-4);
    float prow = -0.74 + 0.1 * noise(vec2(panel.w, 7.1));
    float end = 1.0 - smoothstep(-soft, soft, (station ? -along - 0.12 : along) - prow);
    // On a station the stripe runs round it, partway out
    float across = station ? 0.5 * abs(along + 0.25) : p.x;
    float width = max(fwidth(across), 1e-4);
    float stripe = 1.0 - smoothstep(-width, width, across - 0.04);
    float line = 1.0 - smoothstep(-width, width, abs(across - 0.062) - 0.006);
    return max(end, max(stripe, line));
  }
  if (kind < 3.5) {
    float at = station ? (along + 0.6 * p.z) / 0.95 : (p.z - 1.15 * p.x - 0.35 * abs(p.y)) / 0.62;
    at += 5.0 * noise(vec2(panel.w, 5.7));
    float soft = max(fwidth(at), 1e-4);
    float f = fract(at);
    float width = 0.2 + 0.16 * noise(vec2(floor(at), panel.w + 8.2));
    // A broad one and a narrow one behind it
    return max(1.0 - smoothstep(-soft, soft, f - width),
               1.0 - smoothstep(-soft, soft, abs(f - width - 0.11) - 0.03));
  }
  float edge = p.y - (station ? 0.07 : 0.13) * p.x + 0.26 * (hullFbm(p * 7.0 + panel.w) - 0.5);
  return 1.0 - smoothstep(-0.03, 0.02, edge);
}

// The livery's mask at `pm` (metres): 1 where its second colour is.
float liveryMask(vec3 pm, bool fitted) {
  float kind = livery.x;
  if (kind < 0.5) return 0.0;
  if (fitted) return paintScheme(vertPos.xyz, kind);
  float size = max(livery.y, 0.5);
  // Where a pattern's cells are only a few pixels across it is its mean (half of each colour), not
  // worked out: a hull seen from afar pays nothing for it.
  float far = smoothstep(0.08, 0.3, length(fwidth(pm / size)));
  if (kind < 1.5) {
    // Countershading: the upper half, its line along the sides gently waving.
    return step(0.0, vertPos.y + 0.05 * sin(vertPos.z * 7.0 + panel.w));
  }
  if (far >= 1.0) return 0.5;
  return mix(liveryPattern(pm, kind, size), 0.5, far);
}

// The light out of a nozzle at `q` across its mouth (0 its axis, 1 its rim), seen along `v` (from the hull to the
// eye, the mesh's axes, +z aft). The throat lies half a radius down the bell, so it moves behind the rim as the
// eye moves round. Where the nozzle is a few pixels across, its throat is as wide as a pixel and as much fainter.
vec3 nozzleGlow(vec2 q, vec3 v, float burn, float heat) {
  float s = length(q);
  float px = min(fwidth(s), 1.0);
  float rim = 1.0 - smoothstep(0.86 - px, 0.9 + px, s);
  vec2 deep = q - v.xy / max(v.z, 0.35) * 0.5;
  float spread = 0.075 + px * px;
  float throat = exp(-dot(deep, deep) / spread) * 0.075 / spread;
  // The wall: hottest by the throat, ribbed with the pipes that cool it.
  float wall = clamp(1.0 - s / 0.9, 0.0, 1.0);
  float ribs = 1.0 - 0.3 * step(0.5, fract(atan(q.y, q.x) * 36.0 / 6.2831853))
    * (1.0 - smoothstep(0.15, 0.5, 36.0 * px / (6.2831853 * max(s, 0.1))));
  float hot = heat * (0.2 + 0.8 * wall);
  vec3 metal = mix(vec3(0.8, 0.07, 0.015), vec3(1.0, 0.36, 0.09), hot) * hot * hot * 0.6 * ribs;
  vec3 drive = engine.xyz * engine.w;
  vec3 flame = drive * (throat * 1.1 + wall * wall * 0.12 * ribs) + vec3(engine.w * 0.7 * throat * throat * throat);
  return (metal + flame * burn) * rim;
}

void main() {
  fadeOut();
  vec3 N = normalize(normal);
  // The normal in the mesh's own space (the world normal is mWorldIT's; back through mWorld's
  // transpose): faces, sides and the tail are told apart in the mesh's frame, as positions are.
  vec3 Nm = normalize((transpose(mWorld) * vec4(N, 0.0)).xyz);
  // Mesh units per metre (of detail: a station's details are drawn larger, true sizes being lost at its size).
  float tag = uv.y;
  bool fitted = tag > TAG_FITTED - 0.5;
  float fit = fitted ? floor((tag - TAG_FITTED) * 20.0 + 0.5) : -1.0;
  bool farLevel = fit > 9.5;
  if (farLevel) fit -= 10.0;
  // Its plates, seams and tones are in the mesh: none are painted over them.
  bool modelled = fitted && !farLevel;
  float metre = (fitted ? FITTED_SCALE : max(pattern.z, 1.0)) / max(scale * 1.0e4, 1e-3);
  // The metal texture at its true size, `METAL_TILE_M` a tile, whatever the hull's size. Seen from
  // farther, where a tile is only a few pixels across, it fades to its mean (its last mip): its plates'
  // differing tones would read as a mosaic over the hull's own plating.
  vec3 uvw = abs(vertPos.xyz) / (metre * METAL_TILE_M);
  vec2 uvMetal = triplanarCoords(uvw);
  // A modelled hull shows none of it: its plates are its own, and the texture's would lie over them as a maze.
  float near = fitted ? 0.0 : 1.0 - smoothstep(1.0 / 32.0, 1.0 / 8.0, length(fwidth(uvw)));
  vec3 diff = linear(mix(textureLod(texDiffuse, uvMetal, 16.0), texture(texDiffuse, uvMetal), near).xyz);
  float gloss = 1.0 - mix(textureLod(texSpec, uvMetal, 16.0), texture(texSpec, uvMetal), near).x;
  vec3 bare = diff; // the metal under the paint (scratches show it)

  // Paint over the metal: the paint's colour, still showing the metal's wear. The wear is the
  // metal texture's variation about its mean, not its brightness (a dark texture made every paint
  // nearly black), and is scaled so a paint ends up the albedo its colour says: the hull's output is
  // scaled by 3 x 2 pi and its occlusion channel's 0.15 (the hull's `albedo`) below.
  float wear = mix(1.0, dot(diff, vec3(0.3, 0.6, 0.1)) / METAL_MEAN, METAL_WEAR) * PAINT_SCALE;
  // A station's metal texture is seen far coarser than a ship's: its blotches are evened out and
  // the paint covers more of it.
  float paint = hullColor.w;
  bool station = pattern.w > 0.5;
  if (station) {
    wear = mix(wear, PAINT_SCALE, 0.6);
    paint = max(paint, 0.92);
  }
  if (modelled) wear = mix(wear, PAINT_SCALE, 0.6);
  // Its age and upkeep: `worn` is what the years left on it unmended, `mended` how much was redone.
  float age = drawUser[2].x;
  float upkeep = drawUser[2].y;
  float wearSeed = drawUser[2].z;
  float worn = age * (1.0 - 0.75 * upkeep);
  float mended = age * upkeep;
  // Where it is, in metres from its middle (of detail, on a station).
  vec3 pmw = vertPos.xyz / metre;
  // The paint: the style's colour and its livery's, on a modelled station too.
  vec3 paintColor = hullColor.xyz;
  if (fitted || !station) paintColor = mix(paintColor, liveryColor.xyz, liveryMask(pmw, fitted) * livery.z);
  vec3 freshPaint = paintColor;
  // Faded, chalky paint where the years were left on it: more on the upper side, the most exposed.
  float faded = worn * (0.45 + 0.35 * max(Nm.y, 0.0));
  paintColor = mix(paintColor, vec3(dot(paintColor, vec3(0.3, 0.6, 0.1))) * 1.2 + 0.035, faded * 0.85);
  diff = mix(diff, paintColor * wear, paint);
  // Large, faint patches of tone over the whole hull, more of them as it ages: no hull is one even colour.
  float macro = hullFbm(pmw / 30.0 + wearSeed);
  diff *= (0.94 + 0.12 * macro) * (1.0 - 0.25 * worn * smoothstep(0.45, 0.8, macro));
  // A modelled hull's sheen varies in soft patches from plate to plate, in place of the texture's.
  if (fitted) gloss = clamp(gloss + (hullNoise(pmw / 4.0 + wearSeed) - 0.5) * 0.16, 0.05, 1.0);
  // How much of the surface the paint still coats (scratches cut through it): paint, a dielectric,
  // reflects light as it comes; the bare metal in its own colour.
  float coat = paint;
  // Paint is satin, not polished: broad flat sides would mirror the key light. Faded, it is matte.
  gloss = mix(gloss, max(gloss, 0.55), paint);
  gloss = mix(gloss, max(gloss, 0.85), faded * 0.7);

  // Plating, in plate sizes on the face (`q` metres): `cell` names a plate, `edge` is how far the
  // point is from its nearest seam, `groove` which way that seam lies.
  vec3 T, B;
  vec2 q = faceCoords(vertPos.xyz, Nm, T, B) / metre;
  // A station's plates are broader still than its windows' scale: hull sections, not a mosaic.
  float plateSize = max(panel.x * (pattern.w > 0.5 && !fitted ? 2.5 : 1.0), 1e-3);
  if (farLevel) {
    // As broad as the modelled ones, and no smaller than some pixels (doubling with distance, so they hold still).
    plateSize *= pattern.w > 0.5 ? 6.0 : 1.5;
    plateSize *= exp2(max(0.0, ceil(log2(max(length(fwidth(q)) * 10.0 / plateSize, 1e-4)))));
  }
  vec2 fc = q / plateSize;
  vec2 cell, groove;
  float edge;
  if (pattern.x > 0.5) {
    // Hexagons (pointy side up), in rows offset by half a hexagon.
    vec2 r = vec2(1.0, 1.7320508);
    vec2 a = mod(fc, r) - 0.5 * r;
    vec2 b = mod(fc - 0.5 * r, r) - 0.5 * r;
    vec2 gv = dot(a, a) < dot(b, b) ? a : b;
    cell = floor((fc - gv) * 2.0 + 0.5);
    vec2 g = abs(gv);
    edge = 0.5 - max(dot(g, vec2(0.5, 0.8660254)), g.x);
    groove = normalize(gv + 1e-5);
  } else {
    // Plates in rows a little longer than tall, each row offset half a plate from the last (a
    // running bond: every other row lines up). Some seams are left out (the plates
    // either side are one: L and T shapes, strips), some plates are split in two either way.
    fc.y *= 1.6;
    float row = floor(fc.y);
    vec2 f0 = vec2(fc.x + 0.5 * mod(row, 2.0), fc.y);
    vec2 base = floor(f0);
    vec2 f = fract(f0);
    vec2 toSide = min(f, 1.0 - f) * vec2(1.0, 1.0 / 1.6);
    // The seam beside: owned by the plate on its left; the seam below or above: by the plate below it.
    float sideOwner = f.x < 0.5 ? base.x - 1.0 : base.x;
    if (noise(vec2(sideOwner, row) * 1.37 + panel.w + 0.11) < pattern.y) toSide.x = 1.0;
    float lowRow = f.y < 0.5 ? row - 1.0 : row;
    float lowX = floor(fc.x + 0.5 * mod(lowRow, 2.0));
    if (noise(vec2(lowX, lowRow) * 2.71 + panel.w + 0.37) < pattern.y) toSide.y = 1.0;
    cell = base;
    float split = noise(base + panel.w + 11.0);
    if (split < 0.2) {
      cell = vec2(base.x * 2.0 + floor(f.x * 2.0), base.y) + 1000.0;
      toSide.x = min(toSide.x, abs(f.x - 0.5));
    } else if (split < 0.32) {
      cell = vec2(base.x, base.y * 2.0 + floor(f.y * 2.0)) + 2000.0;
      toSide.y = min(toSide.y, abs(f.y - 0.5) / 1.6);
    }
    edge = min(toSide.x, toSide.y);
    vec2 toEdge = f - 0.5;
    groove = toSide.x < toSide.y ? vec2(sign(toEdge.x), 0.0) : vec2(0.0, sign(toEdge.y));
  }
  float seamWidth = panel.y / max(panel.x, 1e-3);
  float seam = 1.0 - smoothstep(0.0, max(seamWidth, fwidth(edge)), edge);
  float detail = 1.0 - smoothstep(0.08, 0.3, length(fwidth(fc)));
  // Modelled plates have their own gaps: the seams over them are finer and fainter.
  if (fitted) seam *= modelled ? 0.16 : 0.5;
  seam *= detail;
  // Grime: darker along the seams, fading over a few seam widths.
  float grime = (1.0 - smoothstep(0.0, seamWidth * 6.0, edge)) * detail;
  // Relief: the seams are grooves (the normal turns into them) and each plate sits a little askew,
  // so neighbouring plates catch the light differently. (Mesh-space normal: `T`, `B` are the face's
  // plating axes, and the mesh normal is turned the same way, close enough for small tilts.)
  {
    vec2 askew = (vec2(noise(cell + panel.w + 3.1), noise(cell + panel.w + 7.7)) - 0.5) * 0.06;
    vec2 tilt = (groove * seam * 0.6 + askew * (1.0 - seam)) * detail;
    vec3 Tw = normalize((mWorld * vec4(T, 0.0)).xyz);
    vec3 Bw = normalize((mWorld * vec4(B, 0.0)).xyz);
    N = normalize(N + Tw * tilt.x + Bw * tilt.y);
  }
  // The metal's own relief (its normal map, projected three ways like its colour): fine dents and
  // brushing, fading where it would be finer than a pixel.
  {
    vec3 bump = triplanarBumpmap(texture(texNormal, uvw.yz).xyz, texture(texNormal, uvw.zx).xyz,
                                 texture(texNormal, uvw.xy).xyz);
    vec3 bw = (mWorld * vec4(bump, 0.0)).xyz;
    bw -= N * dot(bw, N);
    float fine = fitted ? 0.0 : 1.0 - smoothstep(0.2, 0.6, length(fwidth(uvw)) * 2048.0 / 64.0);
    N = normalize(N + bw * 0.35 * fine);
  }
  // Patchwork: plates replaced as it was mended, the more the older and the better kept; in fresh
  // paint (unfaded, a shade off the rest) or, more often on a hull kept up worse, bare primer (zinc
  // chromate grey-green or red oxide).
  bool hullFace = tag < 0.5 || abs(tag - TAG_BODY) < 0.5 || (fitted && fit < 2.5 && fit != 1.0);
  if (hullFace && !fitted && noise(cell + wearSeed * 0.37 + 41.0) < mended * 0.35) {
    float r = noise(cell + wearSeed * 0.37 + 57.0);
    if (r < 0.2 + 0.5 * (1.0 - upkeep)) {
      vec3 primer = mix(vec3(0.36, 0.4, 0.3), vec3(0.4, 0.24, 0.19), step(0.5, noise(cell + wearSeed + 3.3)));
      diff = primer * wear;
      gloss = max(gloss, 0.8);
    } else {
      diff = freshPaint * wear * (0.9 + 0.2 * noise(cell + wearSeed + 7.9));
      gloss = mix(gloss, 0.45, 0.6);
    }
  }
  float tone = 1.0 + panel.z * (station ? 0.5 : 1.0) * (noise(cell + panel.w) - 0.5);
  if (modelled) tone = 1.0;
  // A far level's plates differ as the modelled ones do: some a shade lighter or darker, a few dark.
  if (farLevel && hullFace) {
    tone = (0.72 + 0.45 * noise(cell + panel.w)) * (noise(cell + panel.w + 23.0) < 0.12 ? 0.5 : 1.0);
  }
  // Grime along the seams, darker with the years.
  diff *= tone * mix(1.0, 0.45, seam) * mix(1.0, 0.8 - 0.25 * worn, grime);
  gloss = mix(gloss, 0.9, seam);

  // A modelled hull's years in service, over its plates and what stands on them: none is clean, the best kept
  // neither. `pmb` is in metres, or on a hull of kilometres in a share of it, so its dirt shows from afar too.
  float used = 0.55 + 0.45 * worn;
  if (fit == 5.0) diff = accentColor.xyz * wear;
  if (fitted && fit < 5.5 && fit != 4.0) {
    vec3 pmb = vertPos.xyz / max(metre, 1.0 / WOUNDS);
    float blotch = hullFbm(pmb / 11.0 + wearSeed + 31.0);
    float fleck = hullFbm(pmw / 2.6 + wearSeed + 73.0);
    // Paint browns under ultraviolet, most on the side that has faced the star the longest.
    float a = wearSeed * 2.4;
    float sunned = smoothstep(0.25, 1.0, 0.5 + 0.35 * dot(Nm, vec3(cos(a), 0.4, sin(a))) + 0.8 * (blotch - 0.5));
    diff *= mix(vec3(1.0), vec3(0.8, 0.68, 0.5), sunned * used * 0.75);
    // Soot and dust: in the corners first (where little light gets in), in clouds over the open plates, and in
    // streaks along the hull.
    float shelter = 1.0 - clamp(uv.x / HULL_ALBEDO, 0.0, 1.0);
    float streaks = hullNoise(vec3(pmb.xy * 0.9, pmb.z * 0.07) + wearSeed);
    float dirt = 0.6 * shelter + 0.55 * blotch + 0.2 * fleck + 0.3 * smoothstep(0.45, 0.9, streaks);
    dirt = smoothstep(0.42, 0.95, dirt) * used;
    diff *= mix(vec3(1.0), vec3(0.3, 0.27, 0.23), dirt);
    gloss = mix(gloss, 0.92, dirt);
    // Paint flaked off to its primer (red oxide or grey) and to the metal, in groups.
    float flakes = 1.0 - smoothstep(0.3, 0.8, length(fwidth(pmw)));
    if (flakes > 0.0) {
      float loose = 0.62 * fleck + 0.38 * hullNoise(pmw * 2.3 + wearSeed) + 0.35 * (blotch - 0.5);
      float t = 0.74 - 0.1 * used;
      float primed = smoothstep(t, t + 0.025, loose) * flakes;
      float peeled = smoothstep(t + 0.05, t + 0.075, loose) * flakes;
      vec3 primer = mix(vec3(0.17, 0.16, 0.14), vec3(0.2, 0.09, 0.055), step(0.5, hullNoise(pmb / 17.0 + wearSeed)));
      diff = mix(diff, primer * wear, primed);
      diff = mix(diff, bare * 1.5, peeled);
      // Dull, long bare metal: it doesn't mirror the sky.
      gloss = mix(mix(gloss, 0.85, primed), 0.6, peeled);
    }
  }

  // Chips: the paint knocked off to the bare metal, most along the plates' edges, as the years go
  // unmended; gone where they would be finer than a pixel.
  if (paint > 0.0 && worn > 0.0 && !fitted) {
    float chipFade = 1.0 - smoothstep(0.3, 0.8, length(fwidth(pmw * 5.0)));
    float rim = 1.0 - smoothstep(seamWidth, seamWidth * 2.5, edge);
    float chip = smoothstep(0.7, 0.74, hullNoise(pmw * 5.0 + wearSeed) * 0.6 + (rim * 0.3 + 0.12) * worn)
               * chipFade * (1.0 - seam);
    diff = mix(diff, bare * 2.0, chip);
    gloss = mix(gloss, 0.35, chip);
    coat *= 1.0 - chip;
  }

  if (drawUser[2].w > 0.5) {
    // A turret (its mesh forward -z, about -1..1, its muzzles at the front): its barrels' ends
    // sooted by its shots, however it is kept, more the longer it has fired; their metal tinted by
    // the heat, straw to blue toward the muzzle.
    float front = smoothstep(-0.2, -1.0, vertPos.z);
    float streak = hullNoise(vec3(pmw.x * 2.0, pmw.y * 2.0, pmw.z * 0.3) + wearSeed);
    float scorch = front * front * (0.4 + 0.6 * streak) * (0.35 + 0.65 * age);
    diff *= 1.0 - 0.75 * scorch;
    gloss = mix(gloss, 0.9, scorch * 0.6);
    float heat = smoothstep(-0.6, -1.0, vertPos.z) * (0.4 + 0.6 * age);
    vec3 temper = mix(vec3(1.2, 1.0, 0.62), vec3(0.72, 0.72, 1.25), smoothstep(-0.85, -1.0, vertPos.z));
    diff *= mix(vec3(1.0), temper, heat * 0.6);
  } else if (!station) {
    // The faces looking forward meet the dust of space head on: paint worn thin to the metal in
    // places, and pitted.
    float erosion = worn * smoothstep(0.3, 0.9, -Nm.z);
    if (erosion > 0.0) {
      float thin = erosion * 0.4 * smoothstep(0.4, 0.7, hullFbm(pmw / 1.5 + wearSeed));
      diff = mix(diff, bare * 1.2, thin);
      coat *= 1.0 - thin;
      float pitFade = 1.0 - smoothstep(0.3, 0.8, length(fwidth(pmw * 12.0)));
      float pits = step(0.9 - 0.12 * erosion, hullNoise(pmw * 12.0 + wearSeed)) * erosion * pitFade;
      diff *= 1.0 - 0.6 * pits;
    }
    // Toward the engines: soot streaking aft, heavier unmended; the tail's metal tinted by heat,
    // straw to blue.
    float aft = smoothstep(0.35, 1.0, vertPos.z);
    float streak = hullNoise(vec3(pmw.x * 0.8, pmw.y * 0.8, pmw.z * 0.06) + wearSeed);
    float soot = aft * aft * (0.3 + 0.7 * streak) * (0.15 + 0.85 * worn);
    diff *= 1.0 - 0.7 * soot;
    gloss = mix(gloss, 0.9, soot * 0.6);
    float heat = smoothstep(0.82, 1.0, vertPos.z) * (0.3 + 0.7 * age);
    vec3 temper = mix(vec3(1.2, 1.0, 0.62), vec3(0.72, 0.72, 1.25), smoothstep(0.9, 1.0, vertPos.z));
    diff *= mix(vec3(1.0), temper, heat * 0.6);
  }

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

  // Rust (iron oxide, whatever the hull's colours): broad patches broken up by finer noise, gathering at the seams and
  // streaking aft along the hull (space has no down: what runs, runs with the thrust); dark brown to
  // orange, rough, with a stain round each patch. The design's own, and more as the years go unmended.
  float weathering = fitted ? max(features.z * 0.8, used * 0.5) : max(features.z, worn * 0.5);
  if (weathering > 0.0) {
    vec3 pm = pmw;
    float n = hullFbm(pm / 9.0) * 0.65 + hullFbm(vec3(pm.x, pm.y, pm.z * 0.15) / 3.0) * 0.35;
    n += grime * 0.22;
    float t = 1.0 - 0.42 * weathering;
    float rust = smoothstep(t, t + 0.06, n);
    float stain = smoothstep(t - 0.1, t, n) * (1.0 - rust);
    vec3 rustColor = mix(vec3(0.075, 0.04, 0.025), vec3(0.27, 0.115, 0.045), hullNoise(pm / 1.3)) * wear;
    diff *= mix(1.0, 0.8, stain);
    diff = mix(diff, rustColor, rust);
    gloss = mix(gloss, 0.95, rust);
  }

  // Scratches: fine lines through the paint to the bare metal, a direction a plate, sparse; gone
  // where they would be thinner than a pixel.
  float scratches = max(features.w, worn * 0.6) * (fitted ? 0.4 : 1.0);
  if (scratches > 0.0 && hullColor.w > 0.0) {
    float angle = noise(cell + panel.w + 5.3) * 3.14159;
    vec2 dir = vec2(cos(angle), sin(angle));
    float across = dot(q, vec2(-dir.y, dir.x)) * 9.0;
    float along = dot(q, dir) * 0.35;
    float lines = hullNoise(vec3(across, along, cell.x * 3.7 + cell.y * 1.3));
    float fade = 1.0 - smoothstep(0.3, 0.8, fwidth(across));
    float scratch = smoothstep(0.93, 0.97, lines) * fade * scratches * (1.0 - seam);
    diff = mix(diff, bare * 1.6, scratch);
    gloss = mix(gloss, 0.2, scratch);
    coat *= 1.0 - scratch;
  }

  // The tones of modelled plating.
  if (fitted) {
    // A pale paint is toned down more than a dark one: its broad light plates would glare.
    float pale = smoothstep(0.35, 0.8, dot(freshPaint, vec3(0.3, 0.6, 0.1)));
    if (fit == 0.0) diff *= mix(0.9, 0.5, pale);
    else if (fit == 1.0) diff *= mix(0.52, 0.32, pale);
    else if (fit == 2.0) diff *= mix(1.25, 0.8, pale);
    else if (fit == 3.0) { diff *= vec3(0.24, 0.28, 0.36); gloss = 0.35; }
    else if (fit == 4.0) { diff *= 0.09; gloss = 0.9; }
    // Dust and worn paint are lighter than black: dust lies on what is darker than it is, and leaves a paint its hue
    // (raising each channel by itself would turn an orange pink).
    if (fit < 4.0) {
      vec3 dust = fit == 3.0 ? vec3(0.034, 0.034, 0.036) : vec3(0.062, 0.059, 0.055);
      vec3 luma = vec3(0.2126, 0.7152, 0.0722);
      diff += dust * max(0.0, 1.0 - dot(diff, luma) / dot(dust, luma));
    }
  }

  // Inlays: panels in the accent colour, worn like the paint.
  if (abs(tag - TAG_INLAY) < 0.5) diff = accentColor.xyz * wear * tone;

  // How large its wounds are: in its metres, but no smaller than a share of the hull (a mesh about 1 in radius), or a
  // station's would be freckles all over it.
  float wound = max(metre, 1.0 / WOUNDS);

  // Burnt out: soot, char, and embers in the char that cool.
  bool burnt = drawUser[0].x > 0.5;
  float ember = 0.0;
  if (burnt) {
    float age = drawUser[0].y;
    vec3 pm = vertPos.xyz / wound;
    float n = hullFbm(pm / 7.0);
    float charred = smoothstep(0.38, 0.62, n + grime * 0.35);
    float soot = 0.5 + 0.5 * hullNoise(pm / 2.0);
    diff *= mix(0.4 * soot, 0.05, charred);
    gloss = mix(gloss, 0.97, 0.6 + 0.4 * charred);
    float cracks = smoothstep(0.9, 0.97, hullNoise(vec3(pm.x * 1.3, pm.y * 0.45, pm.z * 1.3)));
    float heat = exp(-age / 25.0);
    float flicker = 0.75 + 0.25 * sin(age * 7.0 + n * 23.0);
    // Only a few hot zones smoulder, and a seam glows in fragments, not all along.
    float hot = smoothstep(0.5, 0.64, hullFbm(pm / 18.0 + 5.0));
    float fragments = smoothstep(0.45, 0.6, hullNoise(pm / 1.5));
    ember = (seam * fragments + cracks) * charred * hot * heat * flicker * detail;
  }

  // Hull damage: scorch, then breaches with hot rims (ships in service; a hulk's char covers it).
  float breach = 0.0;
  float damage = burnt ? 0.0 : drawUser[1].x;
  if (damage > 0.01) {
    vec3 pm = vertPos.xyz / wound;
    vec3 off = vec3(drawUser[1].z * 7.31, drawUser[1].z * 3.17, panel.w * 1.9);
    float n = hullFbm(pm / 10.0 + off);
    // Scorch: the noise's highs first, spreading down as the damage grows; sooty at its edge.
    float t = 1.0 - 0.7 * damage;
    float scorch = smoothstep(t - 0.1, t + 0.05, n + grime * 0.25);
    diff *= mix(1.0, 0.1 + 0.15 * hullNoise(pm / 1.7 + off), scorch);
    gloss = mix(gloss, 0.95, scorch * 0.8);
    // Breaches: past a third of the damage, in a few zones only (broad noise: where it was hit
    // hardest), in the heart of the scorch there, ragged by finer noise.
    float b = smoothstep(0.33, 1.0, damage);
    float zone = smoothstep(0.42, 0.56, hullFbm(pm / 12.0 + off.yzx));
    float rag = hullNoise(pm / 2.2 + off * 1.3) * 0.08;
    float tb = 1.0 - 0.4 * b;
    float m = n + rag - (1.0 - zone) * 0.3;
    breach = b > 0.0 ? smoothstep(tb, tb + 0.012, m) : 0.0;
    float rim = b > 0.0 ? smoothstep(tb - 0.04, tb, m) * (1.0 - breach) : 0.0;
    float fresh = exp(-drawUser[1].y / 0.8);
    float flicker = 0.8 + 0.2 * sin(drawUser[1].y * 9.0 + n * 31.0);
    diff = mix(diff, vec3(0.006, 0.005, 0.005), breach);
    gloss = mix(gloss, 1.0, breach);
    ember = max(ember, rim * (0.3 + 0.2 * b + 0.8 * fresh) * flicker);
    // A breach's depths: a dull glow from fires inside, where the hole is deepest.
    ember = max(ember, breach * smoothstep(tb + 0.03, tb + 0.12, n + rag) * 0.25 * flicker);
  }

  // Cut faces: the hull's insides where a broken hull came apart (decks, girders), dark; glowing
  // white-hot along the break at first, cooling like the embers.
  if (abs(tag - TAG_CUT) < 0.5) {
    vec3 pm = vertPos.xyz / metre;
    float deck = step(fract(pm.y / 3.5), 0.12) + step(fract(pm.z / 6.0), 0.08);
    float girder = step(0.55, hullNoise(pm / 2.5));
    diff = vec3(0.03, 0.028, 0.026) * (1.0 + 2.0 * min(deck, 1.0)) * (0.6 + 0.4 * girder);
    gloss = 0.9;
    float age = burnt ? drawUser[0].y : 0.0;
    // Glowing in veins (the break's hottest metal), not all over; cooling over a minute or so.
    float veins = 1.0 - abs(hullFbm(pm / 5.0 + panel.w) * 2.0 - 1.0);
    float glowing = smoothstep(0.82, 0.95, veins) * exp(-age / 35.0);
    ember = max(ember, glowing * (0.75 + 0.25 * sin(age * 5.0 + pm.x)));
  }

  // Canopy: dark tinted glass, smooth, with frame ribs across it.
  if (features.y > 0.5 && abs(tag - TAG_CANOPY) < 0.5) {
    float rib = step(fract(vertPos.z / (1.2 * metre)), 0.08);
    diff = mix(vec3(0.015, 0.025, 0.035), diff * 0.5, rib);
    gloss = mix(0.04, gloss, rib);
  }

  // Windows: rows of small panes along the main body's sides, lit in runs (a deck's stretch lit, the
  // next dark); the unlit ones are dark glass. A station's are at their true size, however large its
  // plates are drawn (`pattern.z`): they show its scale. Its sections are busier or quieter (more or fewer
  // runs lit), and where its panes are smaller than a pixel, blocks of them are lit or dark instead, as
  // many lit as their panes would be on average and coarser the farther it is: lights that hold still,
  // not a shimmer. A turret, in its hull's material, has none.
  bool lit = false;
  if (windows.w > 0.5 && !burnt && breach < 0.5 && abs(tag - TAG_BODY) < 0.5 && drawUser[2].w < 0.5
      && (station ? abs(Nm.z) < 0.5 : abs(Nm.x) > 0.6)) {
    float paneMetre = station ? 1.0 / max(scale * 1.0e4, 1e-3) : metre;
    float cellSize = windows.x * paneMetre;
    vec2 wc;
    float onDeck;
    if (station) {
      // Decks 3.5 m apart along the axis, every one windowed; panes round each side (by arc length).
      float arc = atan(vertPos.y, vertPos.x) * length(vertPos.xy);
      wc = vec2(arc / cellSize, vertPos.z / (3.5 * paneMetre));
      onDeck = 1.0;
    } else {
      // Decks 3.5 m apart, centred on the hull's middle; `windows.z` of them have windows.
      wc = vec2(vertPos.z / cellSize, vertPos.y / (3.5 * paneMetre) + 0.5 * mod(windows.z, 2.0));
    }
    // A station's share of runs lit, by section (48 panes by 24 decks): some busier than others.
    float share = station
      ? clamp(windows.y * (0.3 + 1.2 * noise(floor(wc / vec2(48.0, 24.0)) + panel.w * 3.1)), 0.0, 1.0)
      : windows.y * (1.0 - 0.6 * worn);
    vec2 perPixel = station ? fwidth(wc) : vec2(0.0);
    if (max(perPixel.x, perPixel.y) > 0.7) {
      // Blocks of 2^k panes round and 2^j decks along, each as coarse as a pixel needs that way and eight
      // times longer round the deck: lit runs along a deck, not lone dots that glitter. Each is lit as likely
      // as a pane is (a sixth of its cell is glass, 7 runs in 10 are windowed, `share` of those lit).
      vec2 k = clamp(ceil(log2(max(perPixel, vec2(1e-4)))), vec2(0.0), vec2(8.0)) + vec2(3.0, 0.0);
      vec2 block = floor(wc / exp2(k));
      lit = seam < 0.5 && noise(block * 1.37 + k * vec2(17.3, 11.9) + panel.w * 5.1) < 0.16 * 0.7 * share;
    } else {
      vec2 wcell = floor(wc);
      vec2 wf = fract(wc);
      // Runs of 6 panes; some runs are blank (bulkheads, machinery).
      float run = floor(wcell.x / 6.0);
      float runSeed = noise(vec2(run, wcell.y) + panel.w * 1.7 + (station ? 0.0 : sign(vertPos.x)));
      if (!station) onDeck = step(abs(wcell.y + 0.5 * (1.0 - mod(windows.z, 2.0))), 0.5 * windows.z - 0.25);
      // `windows.w` 2: round pores (a grown hull's glowing vents) instead of panes.
      float pane = windows.w > 1.5
        ? step(length((wf - 0.5) * vec2(1.0, 1.6)), 0.22)
        : step(0.25, wf.x) * step(wf.x, 0.75) * step(station ? 0.34 : 0.42, wf.y) * step(wf.y, station ? 0.66 : 0.58);
      pane *= onDeck * step(0.3, runSeed);
      if (pane * (1.0 - seam) > 0.5) {
        // A hull left to wear has fewer of its runs lit (decks shut, lights out).
        lit = fract(runSeed * 7.13) < share;
        diff = vec3(0.01, 0.015, 0.02);
        gloss = 0.05;
      }
    }
  }

  vec3 c = diff;
  c *= 3.0 * radians(360.0);
  c *= uv.x;
  // Grime (a hull face's tag over 0, up to 0.4: `HullBuilder.grimed`): sooted darker and matte, its paint
  // and its metal alike.
  if (tag < 0.5) {
    c *= 1.0 - 1.75 * tag;
    gloss = mix(gloss, max(gloss, 0.85), tag * 2.0);
  }

  float material = coat > 0.5 ? Material_Paint : Material_Metal;
  if (lit) {
    c = glowColor.xyz * glowColor.w * (station ? 2.5 : 1.0);
    material = Material_NoShade;
  }

  // Modelled windows and light lines.
  bool pane = fit == 6.0;
  if ((pane || fit == 7.0 || fit == 8.0) && !burnt && breach < 0.5) {
    // A run seen from far is its panes and the dark between them.
    float fill = pane ? 1.0 : 0.4;
    c = fit != 7.0 ? glowColor.xyz * glowColor.w * (station ? 2.2 : 1.2) * fill : engine.xyz * engine.w * 0.25;
    material = Material_NoShade;
  }

  // Bridge: its glazed band (a part of its own) lit along its sides and front, split by thin mullions.
  if (features.x > 0.5 && !burnt && abs(tag - TAG_BRIDGE) < 0.5 && abs(Nm.y) < 0.6) {
    float across = abs(Nm.x) > abs(Nm.z) ? vertPos.z : vertPos.x;
    float mullion = step(fract(across / (2.0 * metre)), 0.1);
    if (mullion < 0.5) {
      c = glowColor.xyz * glowColor.w * 0.6;
      material = Material_NoShade;
    }
  }

  // Engines: a station's and a gate's engine-tagged parts are lights, glowing evenly; a ship's are its nozzles.
  if (abs(tag - TAG_ENGINE) < 0.5 && (station || Nm.z > 0.5)) {
    if (station || pattern.w < -0.5) {
      if (!burnt) {
        c = engine.xyz * engine.w;
        material = Material_NoShade;
      }
    } else {
      vec2 q = -Nm.xy / (Nm.z * NOZZLE_LEAN);
      // Down the bell the metal is sooted dark; its rim is bare.
      c *= mix(0.3, 1.0, smoothstep(0.82, 0.92, length(q)));
      gloss = 0.7;
      vec3 v = normalize((transpose(mWorld) * vec4(eye - pos, 0.0)).xyz);
      vec3 glow = burnt ? vec3(0.0) : nozzleGlow(q, v, drawUser[4].x, drawUser[4].y);
      if (max(glow.x, max(glow.y, glow.z)) > 0.02) {
        c = glow;
        material = Material_NoShade;
      }
    }
  }
  // Lights: all their faces glow, in the pattern their tag picks (`navLight`).
  if (!burnt && abs(tag - TAG_LIGHT) < 0.5) {
    c = navLight(floor((tag - TAG_LIGHT) * 20.0 + 0.5), engine.xyz * engine.w);
    material = Material_NoShade;
  }

  // A laser turret's emitters (its inlays) glow in its beam's colour (drawUser[3]: rgb, w its
  // brightness; 0 on any other mesh, whose inlays stay in the accent).
  if (!burnt && drawUser[3].w > 0.0 && abs(tag - TAG_INLAY) < 0.5) {
    c = drawUser[3].xyz * drawUser[3].w;
    material = Material_NoShade;
  }

  // Embers: emissive where they glow.
  if (ember > 0.12) {
    // Hotter is whiter: a fresh rim or break glows yellow-white, a cooling one deep red.
    c = mix(vec3(1.0, 0.33, 0.07), vec3(1.0, 0.75, 0.45), smoothstep(0.8, 2.0, ember)) * ember * 5.0;
    material = Material_NoShade;
  }

  // The gas of the opening the ship sinks into, along the cut.
  vec3 gas;
  if (cutGlow(vertPos, gas)) {
    c = gas;
    material = Material_NoShade;
  }

  setAlbedo(c);
  setAlpha(1.0);
  setDepth();
  setNormal(N);
  setRoughness(gloss);
  setMaterial(material);
  cutHull();
}
