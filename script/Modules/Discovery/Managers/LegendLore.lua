local Registry = require("Core.ECS.Registry")
local Legends = require("Shared.History.Legends")
local LegendTeller = require("Shared.History.LegendTeller")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local LegendTrail = require("Modules.Discovery.Managers.LegendTrail")
local NamedPlaces = require("Modules.Discovery.Managers.NamedPlaces")

-- Design: doc/script/history.md (Places named after legends)

---The legends whose stories the player knows (`Knowledge`'s `legend` space, by legend id): learnt by
---examining a legend's site, by surveying a place named for it, or at a dock of a faction it is about.
---@class LegendLore
local LegendLore = {}

local Level = DiscoveryDefs.Level

local function modelOf()
    local last = require("Modules.History").Genesis.last
    return last and last.model
end

---Whether the player knows a legend's story (every one with discovery off).
---@param id integer
---@return boolean
function LegendLore.knows(id) return Knowledge:knows("legend", id, Level.Surveyed) end

---The player learns a legend's story. Returns whether it is new to them.
---@param id integer|nil
---@param how string
---@return boolean
function LegendLore.learn(id, how)
    local legend = LegendTrail.legendOf(id)
    return legend ~= nil and legend.name ~= nil and Knowledge:learn("legend", id, Level.Surveyed, how, "legend")
end

---The player surveyed a thing (`Discovered`): what it is named for is learnt. A legend's own site tells its
---story once examined.
---@param e table
function LegendLore.onDiscovered(e)
    if e.what == "signal" or e.level < Level.Surveyed or (e.space ~= "field" and e.space ~= "entity") then return end
    LegendLore.learn(NamedPlaces.legendOf(e.entity, e.space == "field" and e.key or nil), "survey")
end

---The history's faction a station belongs to, or nil.
---@param station Entity
---@return integer|nil
local function factionOf(station)
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").factions or {}) do
        for _, own in ipairs(entry.stations) do
            if own.id == station.id then return entry.history end
        end
    end
    return nil
end

---A story told at a station the player docked at: what the station is named for, else a legend of the system
---its faction was in or the player's own deed there, the first the player does not know yet. It is learnt; nil
---when there is none left.
---@param station Entity
---@return string|nil
function LegendLore.heardAt(station)
    local model = modelOf()
    if not model or not model.legends or not Knowledge:enabled() or not Registry:hasEntity(station) then return nil end
    local own = NamedPlaces.legendOf(station)
    if own and LegendLore.learn(own, "docked") then return LegendLore.story(own) end
    local faction = factionOf(station)
    for _, legend in ipairs(faction and Atlas.here and Legends.at(model, Atlas.here) or {}) do
        -- What the player did here everyone here tells, while it has its name.
        local about = legend.who and legend.notable or not legend.who
            and (legend.sides[1] == faction or legend.sides[2] == faction)
        if about and LegendLore.learn(legend.id, "docked") then return LegendLore.story(legend.id) end
    end
    return nil
end

---A legend in a line: its name and what happened.
---@param id integer
---@return string|nil
function LegendLore.story(id)
    local legend = LegendTrail.legendOf(id)
    return legend and string.format("%s. %s", legend.name, LegendTeller.line(modelOf(), legend)) or nil
end

-- The most characters of a story in a row of the map's panel.
local ROW = 30
-- The rows made last, which the panel asks for every frame while its place is selected.
local shown = {}

---The map panel's rows for a place named for a legend the player knows: the legend, then what happened.
---@param entity Entity|nil
---@param index integer|nil An ore field's
---@return { [1]: string, [2]: string }[]
function LegendLore.rowsFor(entity, index)
    local id = NamedPlaces.legendOf(entity, index)
    local legend = LegendTrail.legendOf(id)
    if not legend or not LegendLore.knows(id) then return {} end
    -- A legend's own site carries its name already, and its log. (The map's entry of a field is no entity.)
    if not index and entity and entity:get(require("Modules.Discovery.Components").Signal) then return {} end
    if shown.legend == legend then return shown.rows end
    local rows = { { "Named for", LegendTeller.honours(modelOf(), legend) } }
    local line = ""
    for word in LegendTeller.line(modelOf(), legend):gmatch("%S+") do
        if #line + #word >= ROW then
            rows[#rows + 1] = { "", line }
            line = word
        else
            line = line == "" and word or line .. " " .. word
        end
    end
    rows[#rows + 1] = { "", line }
    shown.legend, shown.rows = legend, rows
    return rows
end

return LegendLore
