/* -- Map parameters (group 2) ---------------------------------------------------
   The per-draw block of the map's shaders (`Modules/Map/Render/MapRenderer`):
   one block for every layer, filled the same way for each draw. Positions are
   relative to the eye: the view matrix only turns, so a layer close to the eye
   keeps its precision whatever its distance from the galaxy's origin.

   Data textures (`RGBA32F`, MAP_TEX_W texels wide, read with `texelFetch`):
   a layer's instance i keeps its texels at i * 4 .. i * 4 + 3.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
  mat4 mapView;     // rotation only: eye at the origin
  mat4 mapProj;
  vec4 mapOrigin;   // xyz: the layer's origin relative to the eye; w: time, seconds
  vec4 mapScreen;   // x, y: viewport size in pixels; z, w: their inverses
  vec4 mapCounts;   // x: instances of the first kind, y: of the second, z: texel of the second's first, w: glow strength
  vec4 mapFade;     // x: blend from the old style to the new; y: layer alpha; z: a hidden instance (-1: none); w: how hidden
  vec4 mapScale;    // x: the camera's distance to its focus; y: the plane's height; z: haze radius; w: grid extent
  vec4 mapGrid;     // x: grid spacing; y: blend towards the next decade; z: grid alpha; w: stalk alpha
  vec4 mapCenter;   // xyz: the grid quad's middle relative to the eye; w: a lit disc's radius (0: none)
  vec4 mapShape;    // x: height scale (1: as they are, 0: flat on the plane); y: volume alpha; z: volume half thickness; w: 1 while the territory is drawn into its texture
  vec4 mapSweep;    // x: the sweep's radius, px from the screen's centre; y: its front's width, px; z: the palette behind it (0: the Map's cyan, 1: Command's amber); w: the front's strength
  vec4 mapAnchor;   // the grid: xy: its quad's middle from its centre, in the plane; z: that distance less the lit disc's radius; w: the grid's extent
  vec4 mapPhase;    // the grid's pattern at its quad's middle: xyz: past a ring of each spacing, in spacings (fine, coarse, major); w: past a spoke
};

const int MAP_TEX_W = 1024;

ivec2 mapTexel(int i) {
  return ivec2(i % MAP_TEX_W, i / MAP_TEX_W);
}

/* A point in clip space, its depth pinned inside the clip volume: the map has no depth test, and a
   galaxy seen from inside a system spans more than a projection's near/far range. */
vec4 mapClip(vec3 v) {
  vec4 c = mapProj * vec4(v, 1.0);
  c.z = 0.5 * c.w;
  return c;
}

/* A galaxy position with its height above the plane (`mapScale.y`) scaled by `mapShape.x`: the map
   flattens into 2D and rises back into 3D. */
vec3 mapShaped(vec3 p) {
  return vec3(p.x, mapScale.y + (p.y - mapScale.y) * mapShape.x, p.z);
}

/* Brightness by distance: things farther than the focus dim, never below `floor`. */
float mapDepthFade(float dist, float floorValue) {
  float k = dist / max(mapScale.x, 1e-12);
  return clamp(1.15 - 0.32 * log2(max(k, 1.0)), floorValue, 1.0);
}

/* The switch between the Map and Command (`MapView:sweep`): a front sweeping out from the screen's
   centre. Behind it the hologram takes the new palette (`mapSweep.z`), ahead of it the old one; at rest
   the front is past every pixel and its strength 0. Take `px` from gl_FragCoord. */
const vec3 MAP_CYAN = vec3(0.29, 0.639, 1.0);
const vec3 MAP_AMBER = vec3(1.0, 0.62, 0.22);

float mapPalette(vec2 px) {
  float d = length(px - 0.5 * mapScreen.xy);
  float behind = 1.0 - smoothstep(mapSweep.x - 2.0, mapSweep.x, d);
  return mix(1.0 - mapSweep.z, mapSweep.z, behind);
}

vec3 mapHolo(vec2 px) {
  return mix(MAP_CYAN, MAP_AMBER, mapPalette(px));
}

/* The front's light at `px`: a bright edge, trailing off behind it. */
float mapSweepFront(vec2 px) {
  float d = length(px - 0.5 * mapScreen.xy);
  float edge = 1.0 - smoothstep(mapSweep.x, mapSweep.x + 2.0, d);
  return mapSweep.w * edge * exp(-max(mapSweep.x - d, 0.0) / max(mapSweep.y, 1.0));
}

/* A vertex outside the clip volume: the primitive is dropped. */
const vec4 MAP_CULLED = vec4(0.0, 0.0, -2.0, 1.0);
