--- What is known of a system's colonies, for the UI (doc/script/colonies.md, "In the UI"): each colony
--- read off its port (`Colony`, `ColonyPort`) as its owner, its people and size, the port it trades
--- through, its settlements on the planet and what its port's market needs for it (and holds of it).
local Registry = require("Core.ECS.Registry")
local Colonies = require("Modules.Colonies.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Factions = require("Modules.Factions.Components")
local Items = require("Shared.Registries.Items")

local ColonyInfo = {}

-- The sizes' names.
local SIZES = { outpost = "Outpost", settlement = "Settlement", city = "City world" }

---@class ColonyNeed
---@field name string the item's name
---@field stock integer how many the port holds

---@class ColonyInfoEntry
---@field station Entity its port
---@field planet Entity|nil the planet it lives on
---@field port string its port's name
---@field planetName string
---@field owner Entity|nil its faction
---@field ownerName string
---@field people number millions
---@field size string "outpost", "settlement" or "city"
---@field sizeName string
---@field founded number the history's year
---@field link string|nil "elevator" or "shuttles"
---@field towns integer settlements on its planet (0 until they are placed)
---@field needs ColonyNeed[] what its port's colony lines take in

local function nameOf(entity, fallback)
    local name = entity and entity:get(NameComponent)
    return name and name:getName() or fallback
end

---What its port's colony lines take in, and how many of each the port holds.
---@param station Entity
---@return ColonyNeed[]
local function needsOf(station)
    local production = station:get(Economy.Production)
    local inventory = station:get(Economy.Inventory)
    local needs, seen = {}, {}
    for _, line in ipairs(production and production:getLines() or {}) do
        local recipe = line.recipe
        if recipe.name and recipe.name:find("^Colony") then
            for _, stack in ipairs(recipe.inputs) do
                local item = stack.item
                if not seen[item.id] then
                    seen[item.id] = true
                    needs[#needs + 1] = {
                        name = Items:displayName(item.id),
                        stock = inventory and InventoryManager:count(inventory, item.id) or 0,
                    }
                end
            end
        end
    end
    return needs
end

---A colony as the UI shows it, read off its port.
---@param station Entity a station with a `Colony`
---@return ColonyInfoEntry|nil
function ColonyInfo.of(station)
    local colony = station and Registry:hasEntity(station) and station:get(Colonies.Colony)
    if not colony then return nil end
    local port = station:get(Colonies.ColonyPort)
    local planetId = port and port:getPlanet()
    local planet = planetId and Registry:getEntityById(planetId)
    if planet and not Registry:hasEntity(planet) then planet = nil end
    local owner = FactionManager:factionOf(station)
    local ColonyPorts = require("Modules.Colonies.Systems.ColonyPortSystem")
    -- Its planet's name: its own, else the one its port is named after ("Bropo I" of "Bropo I Highport").
    local planetName = nameOf(planet, "")
    local portName = nameOf(station, "Port")
    if planetName == "" or planetName:find("Entity$") or planetName == "Planet" then
        planetName = portName:gsub("%s+Highport.*$", "")
    end
    local towns = 0
    for _, r in ipairs(planet and ColonyPorts.settlements[planet.id] or {}) do
        if r.kind == 0 then towns = towns + 1 end
    end
    return {
        station = station, planet = planet, port = portName, planetName = planetName, owner = owner,
        ownerName = owner and owner:get(Factions.Faction):getName() or "Independent",
        people = colony:getPeople(), size = colony:getSize(), sizeName = SIZES[colony:getSize()] or colony:getSize(),
        founded = colony:getFounded(), link = port and port:getLink(), towns = towns, needs = needsOf(station),
    }
end

---Every colony in the live system, the most people first.
---@return ColonyInfoEntry[]
function ColonyInfo.all()
    local out = {}
    for station in Registry:view(Colonies.Colony) do
        local info = ColonyInfo.of(station)
        if info then out[#out + 1] = info end
    end
    table.sort(out, function(a, b) return a.people > b.people end)
    return out
end

---The colonies on a planet (most people first).
---@param planet Entity
---@return ColonyInfoEntry[]
function ColonyInfo.onPlanet(planet)
    local out = {}
    for _, info in ipairs(ColonyInfo.all()) do
        if info.planet and planet and info.planet.id == planet.id then out[#out + 1] = info end
    end
    return out
end

---A faction's colonies here (most people first).
---@param faction Entity
---@return ColonyInfoEntry[]
function ColonyInfo.ofFaction(faction)
    local out = {}
    for _, info in ipairs(ColonyInfo.all()) do
        if info.owner and faction and info.owner.id == faction.id then out[#out + 1] = info end
    end
    return out
end

---Its people, as the UI writes them ("1.98 M", "640 k").
---@param millions number
---@return string
function ColonyInfo.people(millions)
    if millions >= 1 then return string.format("%.2f M", millions) end
    return string.format("%d k", math.floor(millions * 1000 + 0.5))
end

---What its port's market needs and holds of it, in one line ("Steel 12, Energy Cell 0"; "nothing").
---@param info ColonyInfoEntry
---@return string
function ColonyInfo.needsText(info)
    local parts = {}
    for _, need in ipairs(info.needs) do parts[#parts + 1] = string.format("%s %d", need.name, need.stock) end
    return #parts > 0 and table.concat(parts, ", ") or "nothing"
end

---Its owner's colour ({ r, g, b }), or nil.
---@param info ColonyInfoEntry
---@return number[]|nil
function ColonyInfo.color(info)
    local c = info.owner and info.owner:get(Factions.Faction):getColor()
    return c and { c.r, c.g, c.b } or nil
end

---Its rows for an info panel ({ label, value, color = its owner's for the first }): owner, size and
---people, settlements, port, needs.
---@param info ColonyInfoEntry
---@return table[]
function ColonyInfo.rows(info)
    local rows = {
        { "Colony", info.ownerName, color = ColonyInfo.color(info) },
        { "People", string.format("%s · %s", info.sizeName, ColonyInfo.people(info.people)) },
    }
    if info.towns > 0 then rows[#rows + 1] = { "Settlements", tostring(info.towns) } end
    local link = info.link == "elevator" and "elevator" or "shuttles"
    rows[#rows + 1] = { "Port", string.format("%s · %s", info.port, link) }
    rows[#rows + 1] = { "Needs", ColonyInfo.needsText(info) }
    return rows
end

---The info-panel rows of the colonies `entity` stands for: a colony's port, or a planet's or moon's
---colonies. Empty for anything else.
---@param entity Entity|nil
---@return table[]
function ColonyInfo.rowsFor(entity)
    if not entity or not Registry:hasEntity(entity) then return {} end
    local infos = entity:get(Colonies.Colony) and { ColonyInfo.of(entity) } or ColonyInfo.onPlanet(entity)
    local out = {}
    for _, info in ipairs(infos) do
        for _, row in ipairs(ColonyInfo.rows(info)) do out[#out + 1] = row end
    end
    return out
end

return ColonyInfo
