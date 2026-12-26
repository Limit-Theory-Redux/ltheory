#version 330

// A colour table over the finished picture (RenderCoreSystem:colorTable): a display value in, a display value out.
#group 2
layout(std140) uniform Params {
    float strength;   // how much of it, 0..1
    float size;       // its entries along a side
    float flip;       // 1: upside down (the interface draws a texture's first row at the top, a picture is drawn
                      // with it at the bottom)
};
#group 3
uniform sampler2D src;
uniform sampler3D lut;

in vec2 uv;
out vec4 outColor;

void main() {
    vec4 c = texture(src, vec2(uv.x, mix(uv.y, 1.0 - uv.y, flip)));
    // Texel centres span 0..1
    vec3 at = clamp(c.rgb, 0.0, 1.0) * ((size - 1.0) / size) + 0.5 / size;
    outColor = vec4(mix(c.rgb, texture(lut, at).rgb, strength), c.a);
}
