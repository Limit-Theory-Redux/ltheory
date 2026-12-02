-- How data saved under an older schema version becomes data of the current one. One registry for
-- every kind a save holds: components (kind id = their `SaveSchema` id) and sections (kind id = the
-- section id).
--
--   SaveMigrations.register("DefenseComponent", 1, function(rec, ctx)
--       rec._currentShield, rec.shield = rec.shield, nil -- v1 -> v2: renamed
--       return rec
--   end)
--
-- A migration takes the data of version `from` and returns that of `from + 1` (the same table or a
-- new one; nil drops it: a component record is then not added, a section not loaded). Loading
-- data of version v for a kind now at version n runs the migrations v, v+1, ..., n-1 in order. A
-- kind whose chain has a gap, or whose saved version is newer than the code's, is skipped and
-- reported; nothing is ever loaded as if it had the current shape when it does not.
--
-- A component record is migrated one record at a time; a section as a whole.
--
-- Design: doc/script/savegame.md

---@class SaveMigrations
local SaveMigrations = {
    ---@type table<string, table<integer, fun(data: table, ctx: SaveContext): table|nil>>
    steps = {},
    ---@type table<string, string>
    renamed = {},
}

---@param kind string A component's kind id or a section's id
---@param from integer The version the migration reads (it writes `from + 1`)
---@param fn fun(data: table, ctx: SaveContext): table|nil
function SaveMigrations.register(kind, from, fn)
    local steps = SaveMigrations.steps[kind] or {}
    SaveMigrations.steps[kind] = steps
    assert(not steps[from], format("SaveMigrations: %s already has a migration from version %d", kind, from))
    steps[from] = fn
end

---Data saved under kind `old` loads as kind `new` (a renamed component class or section). The
---versions continue: `new`'s migrations read what `old` saved.
---@param old string
---@param new string
function SaveMigrations.rename(old, new)
    SaveMigrations.renamed[old] = new
end

---The kind id data saved as `kind` loads as.
---@param kind string
---@return string
function SaveMigrations.current(kind)
    local seen = {}
    while SaveMigrations.renamed[kind] and not seen[kind] do
        seen[kind] = true
        kind = SaveMigrations.renamed[kind]
    end
    return kind
end

---Whether data of `kind` at version `from` can become version `to`, and why not.
---@return boolean ok
---@return string|nil why
function SaveMigrations.canMigrate(kind, from, to)
    if from > to then
        return false, format("saved by a newer game (version %d, this game has %d)", from, to)
    end
    local steps = SaveMigrations.steps[kind] or {}
    for v = from, to - 1 do
        if not steps[v] then
            return false, format("no migration from version %d to %d", v, v + 1)
        end
    end
    return true
end

---Runs the migrations of `kind` from `from` up to `to`.
---@param kind string
---@param from integer
---@param to integer
---@param data table
---@param ctx SaveContext
---@return table|nil
function SaveMigrations.migrate(kind, from, to, data, ctx)
    local steps = SaveMigrations.steps[kind]
    for v = from, to - 1 do
        if data == nil then return nil end
        data = steps[v](data, ctx)
    end
    return data
end

return SaveMigrations
