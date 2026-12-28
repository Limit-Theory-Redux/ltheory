local Registry         = require("Core.ECS.Registry")
local Celestial        = require("Modules.CelestialObjects.Components")
local EntityPosition   = require("Shared.Helpers.EntityPosition")
local DevTools         = require("Shared.Tools.DevTools")

---Where the developer tools take the player: places of this system by what is there, and other systems by name or by
---what the galaxy and its history know of them. Also what the menu copies out of the game.
---@class DevWorld
local DevWorld = {}

-- Systems a name list holds: more than its columns show at once can't be picked from.
local PER_LIST = 40
local NO_FIELD = "There is no ore field here"

local function historyModel()
    local last = require("Modules.History").Genesis.last
    return last and last.model
end

---The ore field nearest the player's ship: where its middle is.
---@return Position|nil
function DevWorld.nearestField()
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    if not ship then return nil end
    local here, best, bestD = EntityPosition.Get(ship), nil, nil
    for _, spec in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").fields or {}) do
        local at = Position(spec.centre[1], spec.centre[2], spec.centre[3])
        local d = here:distance(at)
        if not bestD or d < bestD then best, bestD = at, d end
    end
    return best
end

---Next to the ore field's rock nearest its middle.
---@return boolean ok
---@return string|nil why
function DevWorld.toField()
    local at = DevWorld.nearestField()
    if not at then return false, NO_FIELD end
    local rock, rockD
    for entity in Registry:view(Celestial.Asteroid) do
        local d = at:distance(EntityPosition.Get(entity))
        if not rockD or d < rockD then rock, rockD = entity, d end
    end
    if not rock then return false, NO_FIELD end
    return DevTools:teleportTo(rock)
end

------------------------------------------------------------------------------
-- Other systems

---The systems of the galaxy, by name.
---@return { id: integer, name: string }[]
function DevWorld.systems()
    local galaxy, list = DevTools.game and DevTools.game.galaxy, {}
    for id, system in pairs(galaxy and galaxy.systems or {}) do
        list[#list + 1] = { id = id, name = system.name or tostring(id) }
    end
    table.sort(list, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    return list
end

---The systems in lists of `PER_LIST` at most, each called by its first and last name.
---@return { name: string, systems: { id: integer, name: string }[], names: string[] }[]
function DevWorld.systemLists()
    local lists, all = {}, DevWorld.systems()
    for i = 1, #all, PER_LIST do
        local list = { systems = {}, names = {} }
        for n = i, math.min(#all, i + PER_LIST - 1) do
            list.systems[#list.systems + 1] = all[n]
            list.names[#list.names + 1] = string.format("%s (%d)", all[n].name, all[n].id)
        end
        list.name = list.systems[1].name .. " to " .. list.systems[#list.systems].name
        lists[#lists + 1] = list
    end
    return lists
end

---Whether a system of the history has a holder that the pirates' kind of state is.
local function heldByPirates(model, id)
    local system = model.systems[id]
    local owner = system and system.owner and model.factions[system.owner]
    return owner ~= nil and require("Shared.History.Seeder").kindOf(owner) == Enums.FactionType.Marauders
end

local function isUnsettled(model, id)
    local system = model.systems[id]
    return system ~= nil and not system.owner and #(system.holdings or {}) == 0
end

local function hasBlackHole(_, id)
    local galaxy = DevTools.game.galaxy
    local star = require("Shared.Galaxy.GalaxyGenerator").primaryStar(galaxy, galaxy.systems[id])
    return star ~= nil and star.type == Enums.Gen.StarTypes.BlackHole
end

---What a system can be looked for by: its words, whether the history has to be known, and the test.
---@type { name: string, history: boolean, test: fun(model: table|nil, id: integer): boolean }[]
DevWorld.Wanted = {
    { name = "Pirates in charge", history = true, test = heldByPirates },
    { name = "A war", history = true, test = DevTools.onFront },
    { name = "Nobody living there", history = true, test = isUnsettled },
    { name = "A black hole", history = false, test = hasBlackHole },
}

---Jumps to the nearest system that has what is wanted.
---@param index integer In `Wanted`
---@return boolean started
---@return string says
function DevWorld.jumpToNearest(index)
    local wanted, model = DevWorld.Wanted[index], historyModel()
    if wanted.history and not model then return false, "This galaxy has no history" end
    local id = DevTools:nearestSystem(function(system) return wanted.test(model, system) end)
    if not id then return false, "No system you could reach has that: " .. wanted.name end
    return DevWorld.jumpTo(id)
end

---@param id integer
---@return boolean started
---@return string says
function DevWorld.jumpTo(id)
    if DevTools.game and id == DevTools.game.galaxySystem then return false, "You are in that system" end
    local ok, why = DevTools:jumpTo(id)
    return ok, ok and "Jumping" or "No jump: " .. tostring(why or "the game doesn't allow it now")
end

---Puts every system of the galaxy on the galaxy map, as star charts do.
---@return string
function DevWorld.chartGalaxy()
    if not require("Modules.Discovery.Managers.Knowledge"):enabled() then
        return "This game shows everything already"
    end
    local Atlas, count = require("Modules.Discovery.Managers.Atlas"), 0
    for _, system in ipairs(DevWorld.systems()) do
        if Atlas:chart(system.id, "bought") then count = count + 1 end
    end
    return string.format("%d systems are new on the galaxy map", count)
end

------------------------------------------------------------------------------
-- Out of the game

---The universe's seed, the system and where the player's ship is, as one line.
---@return string
function DevWorld.whereText()
    local g = DevTools.game
    local id = g and g.galaxySystem
    local system = id and g.galaxy and g.galaxy.systems[id]
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    local at = ship and EntityPosition.Get(ship)
    return string.format("seed %s, system %s (%s), position %s",
        g and g.seed and require("States.GameSave").seedText(g.seed) or "-", system and system.name or "-",
        tostring(id or "-"), at and string.format("%.1f %.1f %.1f", at.x, at.y, at.z) or "-")
end

return DevWorld
