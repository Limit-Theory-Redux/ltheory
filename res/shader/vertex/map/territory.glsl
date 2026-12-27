#include common
#include map_params

/* The territories' cells (`Modules/Map/Render/Territory`), a triangle an instance (texels i*3: two
   corners' x and z in light years from the galaxy's centre, the third's, the colour). Onto the galaxy's
   plane for the floor or, with `mapShape.w`, top-down into the texture the volumes read. */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

out vec3 vView;
flat out vec3 vCell;

#group 2
uniform sampler2D cells;

void main() {
  int i = int(instanceIndex) * 3;
  vec4 ab = texelFetch(cells, mapTexel(i), 0);
  vec4 c = texelFetch(cells, mapTexel(i + 1), 0);
  vCell = texelFetch(cells, mapTexel(i + 2), 0).rgb;
  // The quad's corners are the triangle's three, the last twice: its other half has no area.
  vec2 xz = vertex_uv.y < 0.5 ? (vertex_uv.x < 0.5 ? ab.xy : ab.zw) : c.xy;
  if (mapShape.w > 0.5) {
    vView = vec3(0.0);
    // Texture passes put row 0 at the bottom (NDC y = -1), the way the volumes read it (row 0 at the
    // far side, z = +extent): so +z goes to -y.
    gl_Position = vec4(xz.x / mapScale.w, -xz.y / mapScale.w, 0.5, 1.0);
    return;
  }
  vec3 v = (mapView * vec4(mapCenter.xyz + vec3(xz.x, 0.0, xz.y), 1.0)).xyz;
  vView = v;
  gl_Position = mapClip(v);
}
