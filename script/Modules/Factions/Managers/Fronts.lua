local Registry = require("Core.ECS.Registry")

-- Design: doc/script/factions.md (war fronts)

---The war fronts of the galaxy near a system, read from the history: a system where a faction holds stations is on
---a front when the owner of a system next to it is at war with that faction. It is `WarFrontSystem`'s rule, which
---fights the fronts of the system the player is in, so a front found from afar is there on arrival as long as the
---war goes on. Reading only: nothing here moves a ship.
---@class Fronts
local Fronts = {}

-- Apart from the front's own system in its key.
local SPAN = 1048576

---@class Front
---@field system integer The system it is in
---@field toward integer The system next to it the attacker comes from
---@field attacker integer The history's faction that attacks
---@field defender integer And the one attacked, which holds the most stations there of those it is at war with

local function historyModel()
    local last = require("Modules.History").Genesis.last
    return last and last.model
end

---The front in `system` toward the system `toward` next to it, or nil.
---@param model table
---@param system integer
---@param toward integer
---@return Front|nil
local function between(model, system, toward)
    local here, there = model.systems[system], model.systems[toward]
    local attacker = here and there and there.owner
    if not attacker then return nil end
    local defender, most = nil, 0
    for _, holding in ipairs(here.holdings or {}) do
        local stations = holding.stations or 0
        if holding.faction ~= attacker and stations > most and model:atWar(attacker, holding.faction) then
            defender, most = holding.faction, stations
        end
    end
    return defender and { system = system, toward = toward, attacker = attacker, defender = defender } or nil
end

---The fronts of a system.
---@param system integer
---@return Front[]
function Fronts.of(system)
    local model, list = historyModel(), {}
    local here = model and model.systems[system]
    for _, toward in ipairs(here and here.links or {}) do
        list[#list + 1] = between(model, system, toward)
    end
    return list
end

---The nearest front, at most `jumps` gates away, the system itself first; those `open` refuses are passed over.
---@param from integer
---@param jumps integer
---@param open (fun(system: integer): boolean)|nil
---@return Front|nil
function Fronts.nearest(from, jumps, open)
    local model = historyModel()
    if not model or not model.systems[from] then return nil end
    local ring, seen = { from }, { [from] = true }
    for jump = 0, jumps do
        local next = {}
        for _, system in ipairs(ring) do
            if not open or open(system) then
                local front = Fronts.of(system)[1]
                if front then return front end
            end
            for _, toward in ipairs(jump < jumps and model.systems[system].links or {}) do
                if not seen[toward] then
                    seen[toward] = true
                    next[#next + 1] = toward
                end
            end
        end
        table.sort(next)
        ring = next
    end
    return nil
end

---@param front Front
---@return integer
function Fronts.keyOf(front) return front.system * SPAN + front.toward end

---The front with a key, if there still is one.
---@param key integer
---@return Front|nil
function Fronts.find(key)
    local model = historyModel()
    return model and between(model, math.floor(key / SPAN), key % SPAN) or nil
end

---What a side of a front is called.
---@param id integer
---@return string
function Fronts.nameOf(id)
    local model = historyModel()
    local faction = model and model.factions[id]
    return faction and require("Shared.History.NameCulture").shortName(faction.name) or "Someone"
end

---The front as it is fought here (`WarFrontSystem`), nil in another system.
---@param front Front
---@return WarFront|nil
function Fronts.live(front)
    if require("Modules.Discovery.Managers.Atlas").here ~= front.system then return nil end
    for _, live in ipairs(require("Modules.Factions.Systems.WarFrontSystem"):getFronts()) do
        if live.toward == front.toward and Registry:hasEntity(live.gate) then return live end
    end
    return nil
end

---What the attacker is after: the defenders' station nearest its gate, else the gate.
---@param front Front
---@return Entity|nil
function Fronts.postOf(front)
    local live = Fronts.live(front)
    return live and (require("Modules.Factions.Systems.WarFrontSystem"):targetOf(live) or live.gate)
end

---The battle the attacker, or one that joined its war, fights here now, the largest; nil without one.
---@param front Front
---@return Battle|nil
function Fronts.battleOf(front)
    local live = Fronts.live(front)
    if not live then return nil end
    local attackers = { [live.enemyEntry.entity.id] = true }
    for _, ally in ipairs(live.allies or {}) do attackers[ally.entity.id] = true end
    local best, most = nil, 0
    for _, battle in ipairs(require("Modules.Factions.Systems.BattleSystem"):getBattles()) do
        local attacks, strength = false, 0
        for _, side in ipairs(battle.sides) do
            strength = strength + (side.strength or 0)
            for team in pairs(side.teams) do attacks = attacks or attackers[team] == true end
        end
        if attacks and (not best or strength > most) then best, most = battle, strength end
    end
    return best
end

---Whether a faction is the player's enemy already.
---@param front Front
---@param id integer
---@return boolean
local function isEnemy(front, id)
    local PlayerCommission = require("Modules.Player.Managers.PlayerCommission")
    local model, live = historyModel(), Fronts.live(front)
    if PlayerCommission.realm and model and model:atWar(PlayerCommission.realm, id) then return true end
    local entry = live and require("Modules.Strategy.Systems.LiveHistorySystem").liveOf[id]
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    return entry ~= nil and ship ~= nil and Registry:hasEntity(entry.entity)
        and FactionManager:isHostile(FactionManager:sideOf(ship), entry.entity)
end

---What shooting at a faction's ships brings the player, by what `LawSystem` holds against them: "enemy" when it is
---their enemy already, "none" where it keeps no law, "stations" where its law reaches no farther than its stations,
---"realm" else.
---@param front Front
---@param id integer
---@return "enemy"|"none"|"stations"|"realm"
function Fronts.costOf(front, id)
    if isEnemy(front, id) then return "enemy" end
    return require("Modules.Factions.Systems.LawSystem"):lawOfRealm(id).enforces
end

local COSTS = {
    enemy = "%s is your enemy already.",
    none = "%s keeps no law you could break.",
    stations = "Shoot at %s near its stations: you lose standing, and it hunts you.",
    realm = "Shoot at %s: you lose standing, and it hunts you.",
}

---What each choice at a front means for the player, in a few sentences: watching, and shooting at either side.
---@param front Front
---@return string
function Fronts.choices(front)
    local a, b = Fronts.costOf(front, front.attacker), Fronts.costOf(front, front.defender)
    local parts = { "Watching from a distance costs nothing." }
    if a == b and a ~= "enemy" and a ~= "none" then
        parts[2] = string.format("Shoot at either%s: you lose standing with it, and it hunts you.",
            a == "stations" and " near its stations" or "")
    else
        parts[2] = COSTS[a]:format(Fronts.nameOf(front.attacker))
        parts[3] = COSTS[b]:format(Fronts.nameOf(front.defender))
    end
    parts[#parts + 1] = "Each ship you destroy earns you trust with the other side, should you ever serve it."
    return table.concat(parts, " ")
end

return Fronts
