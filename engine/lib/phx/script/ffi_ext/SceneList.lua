local ffi = require('ffi')
local libphx = require('libphx').lib

-- Hand-written exports (the FFI generator cannot return raw pointers), and the
-- transform struct Lua fills in place (`SceneTransform`, render/gpu/scene_list.rs).
ffi.cdef [[
    typedef struct SceneTransform {
        Matrix   world;
        float    cx, cy, cz;
        float    scale;
        uint32_t index;
        float    fade;
        uint32_t _pad[2];
    } SceneTransform;

    SceneTransform* SceneList_AddTransform(SceneList*);
    SceneTransform* SceneList_AddBody(SceneList*, Renderer const*, RigidBody const*, float, Position const*, float, uint64_t);
    uint8_t const*  SceneList_Visible(SceneList const*);
    float*          SceneList_Users(SceneList*);
]]

local Vec4fPtr = ffi.typeof('Vec4f*')

-- Per-list Lua state, keyed by the list object: the items whose material has a
-- per-draw callback, so `submit` calls it for the survivors only.
--   count            number of callback items this frame (entries past it are stale)
--   items[k]         item index
--   blends[k]        bucket of the item
--   entities[k]      the entity the item was added for
--   fns[k]           the material's callback
---@class (exact) SceneListState
---@field count integer
---@field items integer[]
---@field blends integer[]
---@field entities (Entity|nil)[]
---@field fns (fun(entity: Entity|nil, user: Vec4f))[]

---@type table<SceneList, SceneListState>
local states = setmetatable({}, { __mode = 'k' })

---@param t SceneList
---@param _mt FfiMetatable<SceneList>
function onDef_SceneList(t, _mt)
    t.Create = function()
        local list = assert(Core.ManagedObject(libphx.SceneList_Create(), libphx.SceneList_Free))
        states[list] = { count = 0, items = {}, blends = {}, entities = {}, fns = {} }
        return list
    end
end

-- A `SceneList` collects what the scene passes draw (doc/engine/render-api-v2.md,
-- 3b): `reset()`, then one `addTransform()` per entity and one `addItem(...)`
-- per mesh, then `submit(pass, blend)` once per scene pass. The Lua side only
-- adds the per-draw callbacks (`MaterialType.perDraw`) between Rust's cull and
-- emit steps, so they run for the surviving items and no C-to-Lua call exists.
---@param _t SceneList
---@param mt FfiMetatable<SceneList>
function onDef_SceneList_t(_t, mt)
    local index = mt.__index

    --- Forget last frame's transforms and items.
    index.reset = function(self)
        libphx.SceneList_Reset(self)
        states[self].count = 0
    end

    --- A new transform to fill in place: `t.world` (the body's to-world matrix,
    --- camera-relative), `t.cx/cy/cz` (cull sphere centre, camera-relative) and
    --- `t.scale` (the body's scale; negative = no bounds, never cull). The
    --- pointer is valid until the next `addTransform` or `reset`.
    index.addTransform = function(self)
        return libphx.SceneList_AddTransform(self)
    end

    --- Add a rigid body's transform unless its bounding sphere is behind the
    --- camera or replaced by a far-body dot (returns `nil` in either case).
    ---@param self SceneList
    ---@param rb RigidBody
    ---@param scale number
    ---@param eye Position
    ---@param bound number
    ---@param id EntityId|integer
    ---@return SceneTransform|nil
    index.addBody = function(self, rb, scale, eye, bound, id)
        ---@type SceneTransform|nil
        local t = libphx.SceneList_AddBody(self, Renderer, rb, scale, eye, bound, id)
        if t == nil then return nil end
        return t
    end

    --- One mesh of the entity whose transform has index `transform`
    --- (`t.index`). `material` is a `Material` instance; the item is drawn in
    --- the bucket of its blend mode. `entity` is handed to the material's
    --- `perDraw` callback. Not allowed inside an open pass.
    ---@param self SceneList
    ---@param transform integer
    ---@param mesh Mesh
    ---@param material MaterialInstance
    ---@param entity? Entity
    ---@return integer
    index.addItem = function(self, transform, mesh, material, entity)
        ---@type integer
        local item = libphx.SceneList_AddItem(self, Renderer, transform, mesh, material.handle)
        local perDraw = material.perDraw
        if perDraw then
            local state = states[self]
            local k = state.count + 1
            state.count = k
            state.items[k] = item
            state.blends[k] = material.blend
            state.entities[k] = entity
            state.fns[k] = perDraw
        end
        return item
    end

    --- Draw the bucket `blend` into the open `pass`: frustum cull (unless
    --- `cull == false`), sort by (pipeline, material, mesh) (the alpha bucket
    --- keeps insertion order), call `perDraw(entity, user)` of each surviving
    --- item that has one (`user` is a `Vec4f[7]`: the item's `drawUser`), then
    --- emit the draws. `pass` names the pass for the reader: the draws go to the
    --- Renderer's open pass.
    ---@param self SceneList
    ---@param _pass RenderPass
    ---@param blend BlendMode
    ---@param cull? boolean
    index.submit = function(self, _pass, blend, cull)
        if cull == nil then cull = true end
        libphx.SceneList_Prepare(self, Renderer, blend, cull)

        local state = states[self]
        local count = state.count
        if count > 0 then
            ---@type integer[]
            local visible = libphx.SceneList_Visible(self)
            local users = ffi.cast(Vec4fPtr, libphx.SceneList_Users(self))
            local items, blends, entities, fns = state.items, state.blends, state.entities, state.fns
            for k = 1, count do
                local item = items[k]
                if blends[k] == blend and visible[item] ~= 0 then
                    fns[k](entities[k], users + item * 7)
                end
            end
        end

        libphx.SceneList_Emit(self, Renderer)
    end
end
