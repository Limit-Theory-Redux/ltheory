// The channel of a storm's discharge (BoltShape, paired with effect/storm_bolt): a ribbon turned to
// the eye along each channel. A corner's vertex_position is the channel's middle, vertex_normal the
// way it runs, as long as it is wide; vertex_uv.x its side times 1 + how far from the root it lies
// (0..1), y how bright it is there. A channel narrower than a pixel is drawn a pixel wide and as much
// dimmer; the ribbon is wider than the channel by its glow.
#include vertex_scene
#include math

#define grown (drawUser[1].w)   // how far the discharge has grown out from its root (0..1)

// x pixels from the channel's middle, y half the width it is drawn with, z half its own, w the ribbon's
out vec4 bolt;
// How bright it is here
out float shine;

const float GLOW = 6.0;     // the ribbon's half width, in the channel's as drawn
const float WIDEST = 24.0;  // pixels of 1080 lines: a channel next to the eye is no wider

void main() {
  VS_BEGIN
  vec4 world = mWorld * vec4(vertex_position, 1.0);
  pos = world.xyz;
  vec3 dir = mat3(mWorld) * vertex_normal;
  float width = length(dir);
  vec4 c = mProj * (mView * world);
  vec4 d = mProj * (mView * vec4(dir / max(width, 1e-20), 0.0));
  // Which way the channel runs on screen
  vec2 halfVp = 0.5 * ubo_viewport.zw;
  vec2 along = (d.xy * c.w - c.xy * d.w) * halfVp;
  along /= max(length(along), 1e-20);

  float px = ubo_viewport.w / 1080.0;
  float own = min(width * halfVp.y * mProj[1][1] / max(c.w, 1e-6), WIDEST * px);
  float drawn = max(own, 0.7 * px);
  float side = vertex_uv.x < 0.0 ? -1.0 : 1.0;
  float reach = GLOW * drawn;
  vec2 off = vec2(-along.y, along.x) * (side * reach) / halfVp;
  gl_Position = vec4(c.xy + off * max(c.w, 0.0), c.z, c.w);

  float way = abs(vertex_uv.x) - 1.0;
  bolt = vec4(side * reach, drawn, own, reach);
  shine = vertex_uv.y * (1.0 - smoothstep(grown, grown + 0.05, way));
  VS_END
}
