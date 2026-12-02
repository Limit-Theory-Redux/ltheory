-- Data a load kept without understanding it, to write it back on the next save: the optional
-- sections and component kinds this game does not have, or has only at an older version (a newer
-- game's save, or one made with a mod that is not here). A newer game that loads the save again
-- finds them as they were. Nothing of it is loaded into this game.
--
-- Entity references move between saves (indices are renumbered, entities die), so a kept section
-- is written back with a table from the references inside it, as first written, to the
-- references now ("save.remap", applied by `SaveContext:idOf` while such a section loads). A kept
-- component section's rows follow their entities, and go with them.
--
-- A kind this game writes itself is not kept: what this game saves of it replaces it.
--
-- Design: doc/script/savegame.md#upgrade-rules

---@class SaveOrphan
---@field id string
---@field version integer
---@field data any
---@field rowIds (EntityId|false)[]|nil A component section's entity per row
---@field idsOf table<integer, EntityId|false> The references inside its data -> entities now
---@field remap table|nil The remap its save came with, if it was kept before
---@field load SaveContext The load that kept it

---@class SaveOrphans
local SaveOrphans = {
    ---@type SaveOrphan[]
    kept = {},
}

function SaveOrphans.clear()
    SaveOrphans.kept = {}
end

local PREFIX = "ecs.c."

---Keeps a section the load skipped. `remap` is what the save said its references map to (from a
---kept section of an earlier load), else nil.
---@param id string
---@param section { version: integer, data: any }
---@param ctx SaveContext
---@param remap table<integer, integer|string|false>|nil
function SaveOrphans.keep(id, section, ctx, remap)
    local idsOf = setmetatable({}, { __index = function(_, ref)
        if remap then
            local now = remap[ref]
            if now == false then return false end
            if now ~= nil then ref = now end
        end
        if rawtype(ref) == "string" then return ctx.byKey[ref] or false end
        return ctx.ids[ref] or false
    end })
    local orphan = { id = id, version = section.version, data = section.data, idsOf = idsOf }
    local data = section.data
    if id:sub(1, #PREFIX) == PREFIX and rawtype(data) == "table" and rawtype(data.refs) == "table" then
        orphan.rowIds = {}
        for i = 1, data.count or #data.refs do
            orphan.rowIds[i] = ctx:idOf(data.refs[i]) or false
        end
    end
    -- The references the data may hold, as first written: the ones the save's remap names, else
    -- every index of the save it came from.
    orphan.remap, orphan.load = remap, ctx
    table.insert(SaveOrphans.kept, orphan)
end

---The sections to write back, given what this save writes itself (`written`: id -> true), and the
---remap table for them.
---@param ctx SaveContext The save's
---@param written table<string, true>
---@return { id: string, version: integer, data: any }[] sections
---@return table|nil remap { [sectionId] = { [ref as written] = ref now | false } }
function SaveOrphans.collect(ctx, written)
    local sections, remap = {}, {}
    local any = false
    for _, o in ipairs(SaveOrphans.kept) do
        if not written[o.id] then
            local data = o.data
            if o.rowIds then
                -- Rows follow their entities: written with today's references, dropped with them.
                local refs, columns, n = {}, {}, 0
                local keep = {}
                for i, id in ipairs(o.rowIds) do
                    local ref = id and ctx:refOf(id)
                    if ref ~= nil then
                        n = n + 1
                        refs[n] = ref
                        keep[n] = i
                    end
                end
                for field, col in pairs(data.columns or {}) do
                    local c = {}
                    for j, i in ipairs(keep) do c[j] = col[i] end
                    columns[field] = c
                end
                data = { count = n, refs = refs, columns = columns }
            end
            -- Every reference the data may hold: what the save it came from numbered.
            local map = {}
            local olds = {}
            if o.remap then
                for old in pairs(o.remap) do olds[#olds + 1] = old end
            else
                for old = 1, o.load.entityCount or 0 do olds[old] = old end
            end
            for _, old in ipairs(olds) do
                local id = o.idsOf[old]
                local ref = id and ctx.indexOf[id] or (id and ctx.keyOf[id]) or nil
                map[old] = ref ~= nil and ref or false
            end
            remap[o.id] = map
            any = true
            sections[#sections + 1] = { id = o.id, version = o.version, data = data }
        end
    end
    return sections, any and remap or nil
end

return SaveOrphans
