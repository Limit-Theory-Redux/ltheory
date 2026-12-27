// A screen setup picture (`Render/PicturePreview`): the finished sky (`src`), a patch of black or white in it,
// and over that a ship of exact screen values (`mark`, alpha above 0 where it is).
#include fragment

#group 2
layout(std140) uniform Params {
    vec4 hole;   // the patch. x: its shade, y: its radius against the picture's height, z: its edge's width, w: width over height
};
#group 3
uniform sampler2D src;
uniform sampler2D mark;

void main() {
  ivec2 at = ivec2(gl_FragCoord.xy);
  vec3 sky = texelFetch(src, at, 0).rgb;
  float away = length((uv - 0.5) * vec2(hole.w, 1.0));
  vec3 ground = mix(vec3(hole.x), sky, smoothstep(hole.y, hole.y + hole.z, away));
  vec4 ship = texelFetch(mark, at, 0);
  outColor = vec4(ship.a > 0.5 ? ship.rgb : ground, 1.0);
}
