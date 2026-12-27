local Registry = require("Core.ECS.Registry")
local Config = require("Config.Economy.ConvoyConfig")
local Convoys = require("Modules.Convoys.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local ConvoyShips = require("Modules.Convoys.Managers.ConvoyShips")

-- Design: doc/script/convoys.md ("Raiders")

---The raiders that go for a convoy: marauders of the system it flies through, sent by the chief of a band
---who finds it worth it (`choose`), on direct orders while they gather and fight its guards. With the
---guards gone they are let go, and their captains hold up its cargo ships by the raid rules there are
---(`CombatAgentSystem:raid`).
---@class ConvoyRaiders
local ConvoyRaiders = {}

---@class RaiderBand
---@field faction Entity
---@field ships Entity[] Its armed ships free for a raid

---The marauder bands in the system, with their ships that are free for a raid.
---@param accepts (fun(band: Entity): boolean)|nil Which bands; all without it
---@return RaiderBand[]
function ConvoyRaiders.freeBands(accepts)
    local list, of = {}, {}
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        local ship = entry.entity
        local agent = Registry:hasEntity(ship) and ConvoyShips.agentOf(ship)
        if agent and not agent.command and not ship:get(Convoys.Member)
            and ship:get(ConstructComponents.WeaponControl) then
            local own = FactionManager:factionOf(ship)
            if own and FactionManager:isMarauders(own) and (not accepts or accepts(own)) then
                local band = of[own.id]
                if not band then
                    band = { faction = own, ships = {} }
                    of[own.id], list[#list + 1] = band, band
                end
                band.ships[#band.ships + 1] = ship
            end
        end
    end
    return list
end

---The bands hostile to a convoy (`freeBands`); not a pirate realm the convoy's faction holds a pass of.
---@param faction Entity The convoy's
---@return RaiderBand[]
function ConvoyRaiders.bands(faction)
    local realm = require("Modules.Factions.Systems.PirateRealmSystem")
    return ConvoyRaiders.freeBands(function(own)
        return FactionManager:isHostile(own, faction) and not realm:passHeld(own, faction.id)
    end)
end

---How bold a band's chief is, -1 to 1: the ruler of a pirate realm as the history knows them, 0 for any other.
---@param band Entity
---@return number
function ConvoyRaiders.boldnessOf(band)
    local live = require("Modules.Strategy.Systems.LiveHistorySystem")
    local model, id = live:model(), live.factionOf[band.id]
    local realm = model and id and model.factions[id]
    return realm and require("Shared.History.Civ.StrategyProcess").boldness(model, realm) or 0
end

---How many ships a chief sends after a convoy, 0 when they let it pass: they weigh its cargo by the odds
---against its guards, and how bold they are says what they settle for.
---@param boldness number -1..1
---@param ships integer They have
---@param guards integer
---@param value number The cargo's worth
---@param carriers integer|nil The ships it takes to carry it, when that says how many go too
---@return integer count
---@return number loot The cargo's worth times the odds
function ConvoyRaiders.choose(boldness, ships, guards, value, carriers)
    local count = math.min(ships, Config.raidersMost, math.max(guards + 2, carriers or 0))
    if count < Config.raidersLeast then return 0, 0 end
    local odds = count * count / (count * count + guards * guards)
    local loot = value * odds
    if odds < Config.raidOdds * (1 - Config.boldOdds * boldness)
        or loot < Config.raidValue / 2 * (1 - Config.boldLoot * boldness) then
        return 0, loot
    end
    return count, loot
end

---Has the chief of a band who wants a convoy most gather ships where it will pass.
---@param convoy Convoy
---@param faction Entity
---@param guards integer Its guards
---@param ambush Position
---@return boolean gathered
function ConvoyRaiders.gather(convoy, faction, guards, ambush)
    local band, count, most
    for _, other in ipairs(ConvoyRaiders.bands(faction)) do
        local ships, loot = ConvoyRaiders.choose(ConvoyRaiders.boldnessOf(other.faction), #other.ships, guards, convoy.value)
        if ships > 0 and (not most or loot > most) then band, count, most = other, ships, loot end
    end
    if not band then return false end
    local free = band.ships
    table.sort(free, function(a, b)
        local da, db = ConvoyShips.at(a):distance(ambush), ConvoyShips.at(b):distance(ambush)
        if da ~= db then return da < db end
        return a.id < b.id
    end)
    for i = 1, count do
        free[i]:add(Convoys.Member(convoy.key, "raider", i))
        ConvoyShips.send(free[i], ambush)
    end
    Log.Info("[Convoys] %d raiders of %s gather for convoy %s (worth %d, %d guards)", count, tostring(band.faction),
        convoy.key, math.floor(convoy.value), guards)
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
