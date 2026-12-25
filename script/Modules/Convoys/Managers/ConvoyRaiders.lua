local Registry = require("Core.ECS.Registry")
local Config = require("Config.Economy.ConvoyConfig")
local Convoys = require("Modules.Convoys.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local ConvoyShips = require("Modules.Convoys.Managers.ConvoyShips")

-- Design: doc/script/convoys.md ("Raiders")

---The raiders that go for a convoy: marauders of the system it flies through, on direct orders from their
---leader while they gather and fight its guards. With the guards gone they are let go, and their captains
---hold up its cargo ships by the raid rules there are (`CombatAgentSystem:raid`).
---@class ConvoyRaiders
local ConvoyRaiders = {}

---The marauders' armed ships in the system that are free for a raid and hostile to the convoy.
---@param faction Entity The convoy's
---@return Entity[]
function ConvoyRaiders.free(faction)
    local list = {}
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        local ship = entry.entity
        local agent = Registry:hasEntity(ship) and ConvoyShips.agentOf(ship)
        if agent and not agent.command and not ship:get(Convoys.Member)
            and ship:get(ConstructComponents.WeaponControl) then
            local own = FactionManager:factionOf(ship)
            if own and FactionManager:isMarauders(own) and FactionManager:isHostile(own, faction) then
                list[#list + 1] = ship
            end
        end
    end
    return list
end

---Has marauders gather where the convoy will pass, when it is worth it and there are enough of them.
---@param convoy Convoy
---@param faction Entity
---@param guards integer Its guards
---@param ambush Position
---@return boolean gathered
function ConvoyRaiders.gather(convoy, faction, guards, ambush)
    if convoy.value < Config.raidValue then return false end
    local free = ConvoyRaiders.free(faction)
    if #free < math.max(Config.raidersLeast, guards) then return false end
    table.sort(free, function(a, b)
        local da, db = ConvoyShips.at(a):distance(ambush), ConvoyShips.at(b):distance(ambush)
        if da ~= db then return da < db end
        return a.id < b.id
    end)
    local count = math.min(#free, Config.raidersMost, guards + 2)
    for i = 1, count do
        free[i]:add(Convoys.Member(convoy.key, "raider", i))
        ConvoyShips.order(free[i], "move", ambush)
    end
    Log.Info("[Convoys] %d raiders gather for convoy %s (worth %d, %d guards)", count, convoy.key,
        math.floor(convoy.value), guards)
    return true
end

---The raiders' part of a convoy's step while it flies: they wait for it, then set on its guards, each on
---one, and are let go once none is left to fight.
---@param convoy Convoy
---@param lead Entity Its leading ship
---@param guards { ship: Entity }[]
function ConvoyRaiders.step(convoy, lead, guards)
    local raiders = ConvoyShips.membersOf(convoy.key, "raider")
    if #raiders == 0 then
        convoy.raid = "over"
        return
    end
    if convoy.raid == "gather" then
        local at = ConvoyShips.at(lead)
        for _, raider in ipairs(raiders) do
            if ConvoyShips.metres(at, ConvoyShips.at(raider.ship)) <= Config.strikeM then
                convoy.raid = "strike"
                Log.Info("[Convoys] raiders strike convoy %s", convoy.key)
                break
            end
        end
    end
    if convoy.raid ~= "strike" then return end
    if #guards == 0 then return ConvoyRaiders.stop(convoy) end
    for i, raider in ipairs(raiders) do
        local agent = ConvoyShips.agentOf(raider.ship)
        if agent and agent.command ~= "attack" then
            ConvoyShips.order(raider.ship, "attack", guards[(i - 1) % #guards + 1].ship)
        end
    end
end

---Lets the raiders of a convoy go.
---@param convoy Convoy
function ConvoyRaiders.stop(convoy)
    for _, raider in ipairs(ConvoyShips.membersOf(convoy.key, "raider")) do ConvoyShips.release(raider.ship) end
    if convoy.raid then convoy.raid = "over" end
end

return ConvoyRaiders
