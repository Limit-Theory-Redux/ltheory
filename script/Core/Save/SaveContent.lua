-- The game's content as a save names it: items, recipes, ship and station kinds, and the mods that
-- add more. A save never stores a content id that depends on load order (an item's number); it
-- stores the content's name. Names are forever:
--
--   * a renamed item, recipe or kind keeps loading through an alias (`SaveContent.alias`), applied
--     before anything else reads the name;
--   * a removed one is reported where a save names it (`ctx:missingContent`), and the data that
--     needed it is dropped, never loaded as something else;
--   * a name is never given to different content later.
--
-- Each save also carries a manifest of the content and mods it was made with (the "content"
-- section), so a load reports what was added or removed since.
--
-- Design: doc/script/savegame.md#upgrade-rules

---@class SaveContent
local SaveContent = {
    ---@type table<string, table<string, string>> kind -> old name -> new name
    aliases = {},
    ---@type table<string, { version: string }> The mods that add content, by id
    mods = {},
}

---A content name that changed: saves made with `old` load as `new`.
---@param kind "item"|"recipe"|"productionModule"|"shipKind"|"stationKind"|string
---@param old string
---@param new string
function SaveContent.alias(kind, old, new)
    SaveContent.aliases[kind] = SaveContent.aliases[kind] or {}
    SaveContent.aliases[kind][old] = new
end

---The name a saved content name loads as now (following aliases).
---@param kind string
---@param name string|nil
---@return string|nil
function SaveContent.resolve(kind, name)
    local aliases = SaveContent.aliases[kind]
    local seen = {}
    while name and aliases and aliases[name] and not seen[name] do
        seen[name] = true
        name = aliases[name]
    end
    return name
end

---A mod that adds content, for the manifest. Its own saved kinds use ids starting with
---"mod.<id>." and are optional, so a game without the mod skips them, reports them and loads;
---its next save leaves them out.
---@param id string
---@param version string
function SaveContent.registerMod(id, version)
    SaveContent.mods[id] = { version = version }
end

local function sortedKeys(t, filter)
    local out = {}
    for k, v in pairs(t) do
        if rawtype(k) == "string" and (not filter or filter(k, v)) then out[#out + 1] = k end
    end
    table.sort(out)
    return out
end

---The content the game has now, by kind: sorted names.
---@return table<string, string[]>
function SaveContent.manifest()
    local Items = require("Shared.Registries.Items")
    local items = {}
    for id = 1, Items:getItemCount() do
        local def = Items:getDefinition(id)
        if def then items[#items + 1] = (def.group or ""):gsub(" ", "") .. "." .. def.name end
    end
    table.sort(items)
    return {
        item = items,
        recipe = sortedKeys(require("Shared.Definitions.RecipeDefs")),
        productionModule = sortedKeys(require("Shared.Definitions.ProductionModuleDefs"),
            function(_, v) return rawtype(v) == "table" end),
        shipKind = sortedKeys(require("Shared.Definitions.ShipKindDefs"), function(_, v) return rawtype(v) == "table" end),
        stationKind = sortedKeys(require("Shared.Definitions.StationEconomyDefs"), function(_, v) return rawtype(v) == "table" end),
        -- Asteroid base types (`Rulesets.Bases.Standard`): a renamed one keeps loading through an alias.
        baseType = sortedKeys(require("Config.Gen.Rulesets").Bases.Standard.types),
    }
end

local SaveGame = require("Core.Save.SaveGame")

-- The manifest a save was made with. Optional: a game that can't read it still loads the save.
SaveGame.section {
    id = "content",
    version = 1,
    order = -2000,
    optional = true,
    save = function()
        local mods = {}
        for id, mod in pairs(SaveContent.mods) do mods[id] = mod.version end
        local manifest = SaveContent.manifest()
        manifest.mods = mods
        return manifest
    end,
    -- Reports what changed since the save; what a save names and no longer exists is reported
    -- again where it is read.
    load = function(saved, ctx)
        local now = SaveContent.manifest()
        for kind, names in pairs(now) do
            local had, has = {}, {}
            for _, n in ipairs(saved[kind] or {}) do had[n] = true end
            for _, n in ipairs(names) do has[n] = true end
            local removed, added = {}, 0
            for n in pairs(had) do
                if not has[SaveContent.resolve(kind, n)] then removed[#removed + 1] = n end
            end
            for n in pairs(has) do if not had[n] then added = added + 1 end end
            table.sort(removed)
            if #removed > 0 then ctx:warn("content: %d %s gone since the save: %s", #removed, kind, table.concat(removed, ", ")) end
            if added > 0 then Log.Info("Save: content: %d %s added since the save", added, kind) end
        end
        for id, version in pairs(saved.mods or {}) do
            local mod = SaveContent.mods[id]
            if not mod then
                ctx:warn("mod %s (%s) the save was made with is not here: its data is kept but not loaded", id, version)
            elseif mod.version ~= version then
                ctx:warn("mod %s was %s when saved, is %s now", id, version, mod.version)
            end
        end
    end,
}

return SaveContent
