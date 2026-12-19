--- Per-system exploration & resource survey log.
---
--- Automatically records what the player has discovered in each star system:
---   * Resources obtained or surveyed (ores mined/prospected, gas scooped,
---     solar/radiation plasma collected, salvage recovered)
---   * Stations & outposts observed in the system (name, archetype, owner)
---   * Factions observed controlling stations or space in the system
---
--- Persisted in `SaveGame.lua` and displayed on the Galaxy Map system card.

local Items = require("Shared.Registries.Items")

---@class SystemResourceEntry
---@field itemId integer
---@field kind string "ore"|"gas"|"solar"|"salvage"
---@field count integer total units obtained (0 if surveyed only)
---@field firstSeen number simTime

---@class SystemStationEntry
---@field key string
---@field name string
---@field archetype string|nil
---@field faction string|nil
---@field hideout boolean|nil

---@class SystemSurveyRecord
---@field visited boolean
---@field firstVisited number
---@field resources table<integer, SystemResourceEntry>
---@field stations table<string, SystemStationEntry>
---@field factions table<string, boolean>

---@alias SystemSurveySave table<integer, SystemSurveyRecord>

---@class SystemSurveyLog
local SystemSurveyLog = {
    ---@type table<integer, SystemSurveyRecord>
    systems = {},
}

function SystemSurveyLog:reset()
    self.systems = {}
end

---@param systemId integer
---@param simTime number|nil
---@return SystemSurveyRecord
function SystemSurveyLog:ensure(systemId, simTime)
    local id = systemId or 1
    local rec = self.systems[id]
    if not rec then
        rec = {
            visited = false,
            firstVisited = simTime or 0,
            resources = {},
            stations = {},
            factions = {},
        }
        self.systems[id] = rec
    end
    return rec
end

---@param systemId integer
---@return SystemSurveyRecord|nil
function SystemSurveyLog:get(systemId)
    return systemId and self.systems[systemId] or nil
end

--- Mark a system as visited and record its visible stations and factions.
---@param game Meridian
function SystemSurveyLog:recordSystemVisit(game)
    if not game then return end
    local sysId = game.currentSystemId or 1
    local rec = self:ensure(sysId, game.simTime or 0)
    rec.visited = true
    local places = game.npcs and game.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.key and (not dock.hideout or (game.revealedHideouts and game.revealedHideouts[dock.key])) then
            local station = dock.entity
            local archetype = station and station.stationArchetype or (dock.outpost and "outpost") or nil
            rec.stations[dock.key] = {
                key = dock.key,
                name = dock.label or "Station",
                archetype = archetype,
                faction = dock.faction,
                hideout = dock.hideout and true or nil,
            }
            if dock.faction then
                rec.factions[dock.faction] = true
            end
        end
    end
end

--- Record a resource obtained or surveyed in `systemId`.
--- Notifies the player log the first time a resource is logged in this system.
---@param systemId integer
---@param itemId integer
---@param kind string "ore"|"gas"|"solar"|"salvage"
---@param units integer|nil
---@param game Meridian|nil
---@return boolean isNew
function SystemSurveyLog:recordResource(systemId, itemId, kind, units, game)
    if not systemId or not itemId then return false end
    local rec = self:ensure(systemId, game and game.simTime or 0)
    rec.visited = true
    local existing = rec.resources[itemId]
    local isNew = (existing == nil)
    if not existing then
        existing = {
            itemId = itemId,
            kind = kind or "ore",
            count = 0,
            firstSeen = game and game.simTime or 0,
        }
        rec.resources[itemId] = existing
    end
    if units and units > 0 then
        existing.count = existing.count + math.floor(units)
        if kind == "gas" or kind == "solar" or kind == "salvage" then
            require("Modules.Progression.Academy"):note(kind, units)
        end
    end
    if isNew and game and game.notify then
        local def = Items:getDefinition(itemId)
        local sys = game.galaxy and game.galaxy.systems and game.galaxy.systems[systemId]
        if def then
            game:notify(string.format("Survey log: [%s] recorded in %s.",
                def.displayName, sys and sys.name or "this system"), { 0.45, 0.88, 0.92 })
        end
    end
    return isNew
end

--- Sorted list of resources logged in `systemId`.
---@param systemId integer
---@return { item: ItemDefinition, kind: string, count: integer }[]
function SystemSurveyLog:resourcesIn(systemId)
    local rec = self.systems[systemId]
    if not rec then return {} end
    local out = {}
    for itemId, entry in pairs(rec.resources) do
        local def = Items:getDefinition(itemId)
        if def then
            out[#out + 1] = { item = def, kind = entry.kind or "ore", count = entry.count or 0 }
        end
    end
    table.sort(out, function(a, b)
        if a.kind ~= b.kind then return a.kind < b.kind end
        return (a.item.displayName or "") < (b.item.displayName or "")
    end)
    return out
end

--- Sorted list of known stations in `systemId`.
---@param systemId integer
---@return SystemStationEntry[]
function SystemSurveyLog:stationsIn(systemId)
    local rec = self.systems[systemId]
    if not rec then return {} end
    local out = {}
    for _, st in pairs(rec.stations) do
        out[#out + 1] = st
    end
    table.sort(out, function(a, b) return (a.name or "") < (b.name or "") end)
    return out
end

--- Sorted list of observed faction ids in `systemId`.
---@param systemId integer
---@return string[]
function SystemSurveyLog:factionsIn(systemId)
    local rec = self.systems[systemId]
    if not rec then return {} end
    local out = {}
    for fid in pairs(rec.factions) do
        out[#out + 1] = fid
    end
    table.sort(out)
    return out
end

---@return SystemSurveySave
function SystemSurveyLog:snapshot()
    local out = {}
    for sysId, rec in pairs(self.systems) do
        local res, sts, facs = {}, {}, {}
        for itemId, e in pairs(rec.resources) do
            res[itemId] = { itemId = e.itemId, kind = e.kind, count = e.count, firstSeen = e.firstSeen }
        end
        for k, s in pairs(rec.stations) do
            sts[k] = { key = s.key, name = s.name, archetype = s.archetype, faction = s.faction, hideout = s.hideout }
        end
        for fid in pairs(rec.factions) do
            facs[fid] = true
        end
        out[sysId] = {
            visited = rec.visited,
            firstVisited = rec.firstVisited,
            resources = res,
            stations = sts,
            factions = facs,
        }
    end
    return out
end

---@param data SystemSurveySave|nil
function SystemSurveyLog:restore(data)
    self.systems = {}
    if type(data) ~= "table" then return end
    for sysId, rec in pairs(data) do
        local id = tonumber(sysId) or sysId
        local res, sts, facs = {}, {}, {}
        for itemId, e in pairs(rec.resources or {}) do
            local iid = tonumber(itemId) or itemId
            res[iid] = { itemId = e.itemId or iid, kind = e.kind or "ore", count = e.count or 0, firstSeen = e.firstSeen or 0 }
        end
        for k, s in pairs(rec.stations or {}) do
            sts[k] = { key = s.key or k, name = s.name or "Station", archetype = s.archetype, faction = s.faction, hideout = s.hideout }
        end
        for fid in pairs(rec.factions or {}) do
            facs[fid] = true
        end
        self.systems[id] = {
            visited = rec.visited == true,
            firstVisited = rec.firstVisited or 0,
            resources = res,
            stations = sts,
            factions = facs,
        }
    end
end

return SystemSurveyLog
