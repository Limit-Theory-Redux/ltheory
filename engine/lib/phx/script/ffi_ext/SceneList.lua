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

    // Every body of a frame at once (render/gpu/scene_bodies.rs declares the same structs).
    typedef struct ScenePart {
        Mesh*     mesh;
        Material* material;
        uint32_t  detail;
        uint32_t  perDraw;
    } ScenePart;

    typedef struct SceneLook {
        ScenePart const* parts;
        Mesh* const*     lods;
        double const*    lodPx;
        double           reach;
        uint32_t         partCount, lodCount, lodPxCount, lodAt;
    } SceneLook;

    typedef struct SceneBody {
        RigidBody const* body;
        SceneLook*       look;
        uint32_t         showNow, _pad;
    } SceneBody;

    typedef struct SceneFrame {
        double        eye[3];
        double        pxPerUnit;
        double const* lodPx;
        double        hysteresis;
        double        right[3], up[3], half[3], texel[3];
        double        casterMaxRadius;
        float         forward[3];
        uint32_t      lodPxCount, casters, cascades;
    } SceneFrame;

    typedef struct SceneCaster {
        float    world[16];
        double   cx, cy, cz, radius;
        uint32_t body, _pad;
    } SceneCaster;

    typedef struct SceneDue {
        uint32_t item, body, part, bucket;
    } SceneDue;

    void               SceneList_AddBodies(SceneList*, Renderer*, SceneBody const*, uint32_t, SceneFrame const*);
    SceneCaster const* SceneList_Casters(SceneList const*, uint32_t*);
    SceneDue const*    SceneList_Due(SceneList const*, uint32_t*);
    SceneTransform* SceneList_AddTransform(SceneList*);
    SceneTransform* SceneList_AddBody(SceneList*, RigidBody const*, Position const*, float, float, float, float);
    uint8_t const*  SceneList_Visible(SceneList const*);
    float*          SceneList_Users(SceneList*);
]]

local Vec4fPtr = ffi.typeof('Vec4f*')
local counted = ffi.new('uint32_t[1]')

-- Per-list Lua state, keyed by the list object: the items whose material has a
-- per-draw callback, so `submit` calls it for the survivors only.
--   count            number of callback items this frame (entries past it are stale)
--   items[k]         item index
--   blends[k]        bucket of the item
--   entities[k]      the entity the item was added for
--   fns[k]           the material's callback
local states = setmetatable({}, { __mode = 'k' })

function onDef_SceneList(t, mt)
    t.Create = function()
        local list = Core.ManagedObject(libphx.SceneList_Create(), libphx.SceneList_Free)
        states[list] = { count = 0, items = {}, blends = {}, entities = {}, fns = {} }
        return list
    end
end

-- A `SceneList` collects what the scene passes draw (doc/engine/render-api-v2.md,
-- 3b): `reset()`, then one `addTransform()` per entity and one `addItem(...)`
-- per mesh, then `submit(pass, blend)` once per scene pass. The Lua side only
-- adds the per-draw callbacks (`MaterialType.perDraw`) between Rust's cull and
-- emit steps, so they run for the surviving items and no C-to-Lua call exists.
function onDef_SceneList_t(t, mt)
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
        return (libphx.SceneList_AddTransform(self))
    end

    --- A body's transform in one call (its cull centre, scale and to-world
    --- matrix, camera-relative to `eye`), or nil when its bounding sphere
    --- (`bound` times its scale) lies wholly behind the eye along `forward`.
    index.addBody = function(self, body, eye, forward, bound)
        local t = libphx.SceneList_AddBody(self, body, eye, forward.x, forward.y, forward.z, bound)
        if t == nil then return nil end
        return t
    end

    --- All bodies of a frame at once: `count` `SceneBody` at `bodies`, in the order they draw, and what they share
    --- (`SceneFrame`). Each gets what `addBody` and an `addItem` for each of its meshes give it, with its level of
    --- detail. The caller holds what the structs point to until the call returns. Not allowed inside an open pass.
    index.addBodies = function(self, bodies, count, frame)
        libphx.SceneList_AddBodies(self, Renderer, bodies, count, frame)
    end

    --- The bodies of the last `addBodies` that can show in the star's shadow map (`SceneCaster`, from 0), and how
    --- many. Valid until the next `addBodies` or `reset`.
    index.casters = function(self)
        local at = libphx.SceneList_Casters(self, counted)
        return at, counted[0]
    end

    --- One mesh of the entity whose transform has index `transform`
    --- (`t.index`). `material` is a `Material` instance; the item is drawn in
    --- the bucket of its blend mode. `entity` is handed to the material's
    --- `perDraw` callback. Not allowed inside an open pass.
    index.addItem = function(self, transform, mesh, material, entity)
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
    --- emit the draws. `fill(owner, due, count, users)` does so for the items of
    --- `addBodies` that ask for it: `count` `SceneDue` at `due`, from 0, each
    --- item's values at `users + item * 7`.
    index.submit = function(self, pass, blend, cull, fill, owner)
        if cull == nil then cull = true end
        libphx.SceneList_Prepare(self, Renderer, blend, cull)

        local state = states[self]
        local count = state.count
        if count > 0 then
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

        if fill then
            local due = libphx.SceneList_Due(self, counted)
            local n = counted[0]
            if n > 0 then fill(owner, due, n, ffi.cast(Vec4fPtr, libphx.SceneList_Users(self))) end
        end

        libphx.SceneList_Emit(self, Renderer)
    end
end
