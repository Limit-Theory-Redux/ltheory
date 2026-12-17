-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class RenderPass
RenderPass = {}

---@param r Renderer
function RenderPass:finish(r) end

-- Bind a pipeline (shader and fixed-function state) for the draws that
-- follow.
---@param r Renderer
---@param pipeline integer
function RenderPass:setPipeline(r, pipeline) end

-- Starts making `pipeline` for this pass's attachments off the render thread, drawing nothing:
-- its shaders compile meanwhile, so a later draw with it in a pass like this one does not wait
-- on them (or waits only for what is left). For a pipeline that is drawn rarely and late (an
-- effect's), warmed early. Pipelines of the fullscreen, `Imm2D` and `Imm3D` layouts (a mesh
-- pipeline: `warm_pipeline_meshes`).
---@param r Renderer
---@param pipeline integer
function RenderPass:warmPipeline(r, pipeline) end

-- `warm_pipeline` for a pipeline of the mesh layout: made for each vertex format of the meshes
-- there are (a material's pipeline, before a mesh of it is first drawn).
---@param r Renderer
---@param pipeline integer
function RenderPass:warmPipelineMeshes(r, pipeline) end

-- Stage pass input `slot` (0..5, group 3's samplers). All
-- staged inputs are bound together before the next draw.
---@param r Renderer
---@param slot integer
---@param view TexView
---@param sampler integer
function RenderPass:setInput(r, slot, view, sampler) end

-- Unbind pass input `slot`.
---@param r Renderer
---@param slot integer
function RenderPass:clearInput(r, slot) end

-- Bind a bind group created with `Renderer:createBindGroup` to its
-- group's units.
---@param r Renderer
---@param group integer
---@param bindGroup BindGroup
function RenderPass:setBindGroup(r, group, bindGroup) end

-- Bind `material`'s group-1 resources (its `MaterialParams` and textures) for the draws that
-- follow, as a scene draw of it does: a draw of its own shaded by a scene
-- material, with a pipeline whose group-1 declarations are the material's. The material must
-- have been committed since it last changed: no resource is written inside a pass.
---@param r Renderer
---@param material Material
function RenderPass:setMaterial(r, material) end

-- Draw `mesh` with the current pipeline.
---@param r Renderer
---@param mesh Mesh
function RenderPass:drawMesh(r, mesh) end

-- Instanced draw of `mesh`: one instance per `InstanceData` (model matrix,
-- color, scale, as vertex attributes 4..9; see `instanced.glsl`). The data
-- is copied into the vertex ring, so the Lua array can be reused at once.
---@param r Renderer
---@param mesh Mesh
---@param instances InstanceData[]
---@param instances_size integer
function RenderPass:drawMeshInstanced(r, mesh, instances, instances_size) end

-- Texture-fetch instancing: one instance per index, a `uint` attribute
-- (location 10) that the vertex shader uses to `texelFetch` the instance
-- transform from a static data texture (see `wvp_instanced_tex.glsl`).
-- The indices are copied into the vertex ring (4 bytes per instance).
---@param r Renderer
---@param mesh Mesh
---@param indices integer[]
---@param indices_size integer
function RenderPass:drawInstancedIndices(r, mesh, indices, indices_size) end

-- Draw the built-in unit quad (pipeline vertex layout `Fullscreen`),
-- scaled to the viewport by the vertex shader.
---@param r Renderer
function RenderPass:drawFullscreen(r) end

-- Restrict drawing to a sub-rectangle of the target. The UI projection
-- follows the new size, like the viewport stack of old did.
---@param r Renderer
---@param x integer
---@param y integer
---@param width integer
---@param height integer
function RenderPass:setViewport(r, x, y, width, height) end

-- Restrict the draws that follow to `[x, y, width, height]`, until
-- `clearScissor` or the end of the pass. A `ClipRect` pushed inside
-- clips further: draws get the overlap of both.
---@param r Renderer
---@param x integer
---@param y integer
---@param width integer
---@param height integer
function RenderPass:setScissor(r, x, y, width, height) end

-- Drop the pass's own scissor; the `ClipRect` stack still applies.
---@param r Renderer
function RenderPass:clearScissor(r) end

-- Replace the model-view part of the UI transform (`mWorldViewUI`) for
-- the draws that follow.
---@param r Renderer
---@param transform Matrix
function RenderPass:setUiTransform(r, transform) end
