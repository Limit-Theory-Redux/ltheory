#ifndef include_fog
#define include_fog

/* -- The space fog at a fragment ---------------------------------------------------
   Everything the fog does to what lies at a point: the global haze, the local
   nebula clouds and the ion storms, lit by the star (with every shadow) and the
   nebula, between the eye and that point. One lookup in the froxel grid
   (include/fog_grid; RenderCoreSystem fills it each frame before the lighting
   composite and binds it with `Renderer:setFogGrid`), at the fragment's own
   distance, so a thing drawn after the composite (an atmosphere, a ring, a
   plume, a shield) sits in the fog at its own depth like the opaque scene does.

   Usage: #include fog, after `fragment` (fogGrid is group 0's third sampler,
   after envMap and irMap).
     fogBackdrop(f, d)     how much of the sky shows through the fog and the detail
     fogTo(p)              rgb: the light the fog adds in front of camera-relative
                           world point p; a: how much of p shows through it
     applyFog(c, p)        c at p as seen through the fog: a surface, or an
                           alpha-blended layer (its alpha unchanged)
     applyFogLight(c, p)   additive light at p (plumes, beams, sparks): only
                           dimmed, the fog's own light is in what lies behind
     applyFogPremult(c, p) a premultiplied-alpha layer at p (fire, smoke): it
                           hides the fog's light behind it by its alpha, so
                           it takes on as much of the light in front
----------------------------------------------------------------------------- */

#include fog_grid
#include haze_depth

#group 0
uniform sampler2D fogGrid;  // light/fog_integrate: rgb the light in front, a what all but the haze lets through

// The fog in front of the point at screen uv `xy`, `dist` from the eye. How much shows through the haze goes by the
// distance alone (include/haze_depth): its wisps are in the light it adds.
vec4 fogAt(vec2 xy, float dist) {
  ivec2 size = textureSize(fogGrid, 0);
  // A grid that holds no fog (1x1, while the fog is off): what it holds
  if (size.x < fogGridTilesX) return texelFetch(fogGrid, ivec2(0), 0);
  vec2 cells = vec2(size) / vec2(float(fogGridTilesX), float(fogGridTilesY));
  float w = clamp(fogGridSliceOf(dist), 0.0, float(fogGridSlices)) - 1.0;
  float k0 = floor(w);
  int k = int(k0);
  vec4 a = k < 0 ? vec4(0.0, 0.0, 0.0, 1.0) : textureLod(fogGrid, fogGridAtlasUV(xy, k, cells), 0.0);
  vec4 b = textureLod(fogGrid, fogGridAtlasUV(xy, min(k + 1, fogGridSlices - 1), cells), 0.0);
  vec4 f = mix(a, b, w - k0);
  f.a *= spaceHazeThrough(dist);
  return f;
}

// How much of the backdrop shows through the fog `f` before it (fogAt at fogGridFar) and the nebulae's detail
// (light/fog_detail's alpha), colour by colour: the haze takes all alike, dust lets red light through more than blue
// (include/dust_cloud's `dustStops`), so the stars redden behind it before they go out.
vec3 fogBackdrop(vec4 f, float detail) {
  float haze = textureSize(fogGrid, 0).x < fogGridTilesX ? 1.0 : spaceHazeThrough(fogGridFar);
  return haze * pow(vec3(max(detail * f.a / haze, 1e-5)), vec3(0.75, 1.0, 1.32));
}

// The fog between the eye and world point p (camera-relative, as the vertex
// shaders' `pos`).
vec4 fogTo(vec3 p) {
  vec4 clip = mProj * (mView * vec4(p, 1.0));
  vec2 ndc = clip.xy / max(clip.w, 1e-30);
  return fogAt(ndc * 0.5 + 0.5, length(p - eye));
}

vec3 applyFog(vec3 c, vec3 p) {
  vec4 f = fogTo(p);
  return c * f.a + f.rgb;
}

vec3 applyFogLight(vec3 c, vec3 p) {
  return c * fogTo(p).a;
}

vec4 applyFogPremult(vec4 c, vec3 p) {
  vec4 f = fogTo(p);
  return vec4(c.rgb * f.a + f.rgb * c.a, c.a);
}

#endif
