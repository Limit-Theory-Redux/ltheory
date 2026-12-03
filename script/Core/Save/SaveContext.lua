local Registry = require("Core.ECS.Registry")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- The state of one save or one load: how entities map to the references a save writes, and the
-- report of what a load skipped, migrated or dropped.
--
-- An entity reference in a save is
--   * an integer: the index of an entity the save holds (1..n, in the entities' creation order),
--   * a string: the key of an entity a load rebuilds instead of reading (`SaveKeys`: the world
--     generated from the seed, "g<n>", and what systems rebuild from their own sections),
--   * nil: an entity that is in neither (destroyed, or transient). The save counts these.
--
-- Design: doc/script/savegame.md

---@class SaveReport
---@field skipped { kind: string, why: string }[]
---@field migrated table<string, { from: integer, to: integer, count: integer }>
---@field droppedFields table<string, table<string, integer>>
---@field warnings string[]
---@field dangling integer
---@field timings table<string, number> CPU seconds a load spent on each step
---@field missingContent table<string, table<string, integer>> Content kind -> saved name -> times named
---@field dropped integer Entities a load could not rebuild (their archetype failed), and dropped

---@class SaveContext
---@field mode "save"|"load"
local SaveContext = Class("SaveContext", function(self, mode)
    self.mode = mode
    -- save: entity id -> index / key
    self.indexOf = {}
    self.keyOf = {}
    -- load: index -> entity id; key -> entity id
    self.ids = {}
    self.byKey = {}
    -- load: every section's data by id, after its migrations (`section`)
    self.sections = {}
    ---@type fun(id: string): any|nil Reads a section on demand (`section`)
    self.readSection = nil
    self.reading = {}
    -- Lookups a save or load builds once and uses for every entity (an index of a system's list).
    self.cache = {}
    ---@type SaveReport
    self.report = { skipped = {}, migrated = {}, droppedFields = {}, warnings = {}, dangling = 0, timings = {},
        missingContent = {}, dropped = 0 }
    -- load: references as a section was written -> as they are now, for data kept from a save that
    -- this game could not read and wrote back (`SaveOrphans`); set while that section loads.
    self.remap = nil
end)

---A point where a save or a load spread over frames may pause (`FrameScheduler:checkpoint`), and say
---how far it is: `fraction` 0..1 of the whole, and what it does (nil keeps the last of either).
---Outside a task it only records the progress.
---@param fraction number|nil
---@param label string|nil
function SaveContext:step(fraction, label)
    if fraction then self.fraction = fraction end
    if label then self.label = label end
    if self.onProgress and (fraction or label) then self.onProgress(self.fraction or 0, self.label or "") end
    FrameScheduler:checkpoint()
end

---The reference a save writes for an entity id; nil (counted) when the entity is not in the save.
---@param id EntityId|nil
---@return integer|string|nil
function SaveContext:refOf(id)
    if id == nil then return nil end
    local ref = self.indexOf[id] or self.keyOf[id]
    if ref == nil then self.report.dangling = self.report.dangling + 1 end
    return ref
end

---The entity id a reference names after a load, or nil.
---@param ref integer|string|nil
---@return EntityId|nil
function SaveContext:idOf(ref)
    if rawtype(ref) == "number" then
        local remap = self.remap
        if remap then
            local now = remap[ref]
            if now == false then return nil end
            if now ~= nil then ref = now end
            if rawtype(ref) == "string" then return self.byKey[ref] end
        end
        return self.ids[ref]
    end
    if rawtype(ref) == "string" then return self.byKey[ref] end
    return nil
end

---A handle to the entity a reference names after a load, or nil.
---@param ref integer|string|nil
---@return Entity|nil
function SaveContext:entityOf(ref)
    local id = self:idOf(ref)
    return id and Registry:getEntityById(id) or nil
end

---Another section's data, as loaded (after its migrations; as saved when no code owns it any more):
---for a migration that moves data between kinds. Nil when the save has no such section.
---@param id string
---@return any
function SaveContext:section(id)
    if self.sections[id] == nil and self.readSection and not self.reading[id] then
        self.reading[id] = true
        self.sections[id] = self.readSection(id)
    end
    return self.sections[id]
end

---@param kind string
---@param why string
function SaveContext:skip(kind, why)
    table.insert(self.report.skipped, { kind = kind, why = why })
    Log.Warn("Save: skipped %s: %s", kind, why)
end

---@param fmt string
function SaveContext:warn(fmt, ...)
    local msg = format(fmt, ...)
    table.insert(self.report.warnings, msg)
    Log.Warn("Save: %s", msg)
end

---@param kind string
---@param from integer
---@param to integer
function SaveContext:migrated(kind, from, to)
    local m = self.report.migrated[kind]
    if not m then
        m = { from = from, to = to, count = 0 }
        self.report.migrated[kind] = m
    end
    m.count = m.count + 1
end

---Content a save names (an item, a recipe, a ship kind) that the game no longer has.
---@param kind string
---@param name string
function SaveContext:missingContent(kind, name)
    local m = self.report.missingContent[kind] or {}
    self.report.missingContent[kind] = m
    m[name] = (m[name] or 0) + 1
end

---@param kind string
---@param field string
function SaveContext:dropField(kind, field)
    local d = self.report.droppedFields[kind] or {}
    self.report.droppedFields[kind] = d
    d[field] = (d[field] or 0) + 1
end

---One line per thing the load did not take as it was saved; empty when everything loaded as is.
---@return string[]
function SaveContext:reportLines()
    local lines = {}
    for _, s in ipairs(self.report.skipped) do lines[#lines + 1] = format("skipped %s: %s", s.kind, s.why) end
    local kinds = {}
    for kind in pairs(self.report.migrated) do kinds[#kinds + 1] = kind end
    table.sort(kinds)
    for _, kind in ipairs(kinds) do
        local m = self.report.migrated[kind]
        lines[#lines + 1] = format("migrated %s v%d -> v%d (%d)", kind, m.from, m.to, m.count)
    end
    kinds = {}
    for kind in pairs(self.report.droppedFields) do kinds[#kinds + 1] = kind end
    table.sort(kinds)
    for _, kind in ipairs(kinds) do
        local fields = {}
        for f, n in pairs(self.report.droppedFields[kind]) do fields[#fields + 1] = format("%s (%d)", f, n) end
        table.sort(fields)
        lines[#lines + 1] = format("dropped fields of %s: %s", kind, table.concat(fields, ", "))
    end
    kinds = {}
    for kind in pairs(self.report.missingContent) do kinds[#kinds + 1] = kind end
    table.sort(kinds)
    for _, kind in ipairs(kinds) do
        local names = {}
        for n, count in pairs(self.report.missingContent[kind]) do names[#names + 1] = format("%s (%d)", n, count) end
        table.sort(names)
        lines[#lines + 1] = format("no %s in this game: %s", kind, table.concat(names, ", "))
    end
    for _, w in ipairs(self.report.warnings) do lines[#lines + 1] = w end
    return lines
end

return SaveContext
