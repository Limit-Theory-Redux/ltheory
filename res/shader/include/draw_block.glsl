#ifndef include_draw_block
#define include_draw_block

/* -- Draw block (group 2) -------------------------------------------------------
   Per-draw data of scene meshes, std140, written into the uniform ring for
   every drawn mesh by `SceneList:submit` and bound as the first block of
   group 2 (dynamic offset). The Rust mirror is `DrawBlock`
   (render/gpu/draw_block.rs); shader creation and the layout parity test
   compare its size and offsets with the reflected block.

   Usage: #include draw_block

   Provides:
     - mWorld   local -> camera-relative world transform (includes the body's scale)
     - mWorldIT inverse transpose of mWorld, for normals
     - drawScale.x  the body's uniform scale (was the `scale` auto-var)
     - drawScale.y  how far its meshes have faded out, 0 drawn fully (`fade` include)
     - drawUser[7]  per-draw values a material fills in (`MaterialType.perDraw`)

   The block must be the first one a shader declares in group 2.
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform DrawBlock {
    mat4 mWorld;
    mat4 mWorldIT;
    vec4 drawScale;        // x = uniform scale, y = fade, z, w = its first and past its last patch (material/planet_terrain)
    vec4 drawUser[7];      // material-defined per-draw values
};

#endif
