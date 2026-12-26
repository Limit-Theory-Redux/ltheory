local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local NameComponent       = require("Modules.Core.Components.NameComponent")
local Economy             = require("Modules.Economy.Components")
local FactionManager      = require("Modules.Factions.Managers.FactionManager")
local Factions            = require("Modules.Factions.Components")
local People              = require("Modules.People.Components")
local PeopleManager       = require("Modules.People.Managers.PeopleManager")
local Items               = require("Shared.Registries.Items")

---Who flies a ship and what it is doing, in words for the player: "Mira Voss", "Steel to Aurora
---Colony". The words come from what the ship's captain and its fight are at now (`EconomyAgentComponent`,
---`CombatAgentComponent`).
---@class ShipBrief
local ShipBrief = {}

---@class ShipBriefWords
---@field captain string|nil Its commander's name
---@field rank string What goes before it: "Capt.", "Adm." for one who leads a fleet, a station's "Leader" or "Governor"
---@field work string|nil What it does
---@field faction string|nil The faction it flies for
---@field group string|nil The battle group it leads: its name and its ships

---@param id integer|nil
---@param player Entity|nil The ship the player flies, called "you"
---@return string|nil
local function nameOf(id, player)
    if player and id == player.id then return "you" end
    local entity = Registry:alive(id)
    local name = entity and entity:get(NameComponent)
    return name and name:getName() or nil
end

---@param text string
---@return string
local function sentence(text) return text:sub(1, 1):upper() .. text:sub(2) end

-- What a fighting ship says of itself that its target and its post don't tell.
local FIGHT_WORDS = { ["fleeing security"] = "Fleeing security", ["making off with cargo"] = "Making off with cargo" }

---A fighting ship's work.
---@param combat CombatAgentComponent
---@param player Entity|nil
---@return string
local function fightWords(combat, player)
    if FIGHT_WORDS[combat.activity] then return FIGHT_WORDS[combat.activity] end
    local raids = combat.task == Enums.CombatTask.Raid
    local target = nameOf(combat.target, player)
    if target then return (raids and not combat.fights and "Hunting " or "Engaging ") .. target end
    if raids then return "Looking for prey" end
    local ward = nameOf(combat.ward, player)
    if ward then return "Escorting " .. ward end
    local post = nameOf(combat.postId, player)
    return post and "Patrolling at " .. post or "Patrolling"
end

---A job's cargo and where it goes: where the ship flies to now, to fetch it or to bring it. Nil for a job
---without cargo.
---@param job EconomyJob
---@param player Entity|nil
---@return string|nil
local function cargoWords(job, player)
    if job.stage == "salvage" then
        local wreck = nameOf(job.source, player)
        return wreck and "Salvaging " .. wreck or "Salvaging"
    end
    if not job.itemId then return nil end
    local item = Items:displayName(job.itemId)
    if job.stage == "mine" then return "Mining " .. item end
    local fetches = job.stage == "buy"
    if not fetches and job.stage ~= "sell" then return nil end
    local place = nameOf(fetches and job.source or job.destination, player)
    return place and item .. (fetches and " from " or " to ") .. place or item
end

---@param ship Entity
---@param player Entity|nil
---@return string|nil
local function workWords(ship, player)
    local combat = ship:get(Factions.CombatAgent)
    if combat then return fightWords(combat, player) end
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if not agent then return nil end
    -- An owner's direct order goes before the job.
    local cargo = not agent.command and agent.job and cargoWords(agent.job, player)
    if cargo then return cargo end
    return agent.activity == "idle" and "Looking for work" or sentence(agent.activity)
end

---@param ship Entity
---@param player Entity|nil The ship the player flies
---@return ShipBriefWords|nil nil for what is no ship and has nobody in charge
function ShipBrief.of(ship, player)
    local commander = PeopleManager:commanderOf(ship)
    local person = commander and commander:get(People.Person)
    if not ship:get(ConstructComponents.ShipData) then
        -- A station with a faction's leader or governor
        local office = person and commander:get(People.Career).office
        return office and { captain = person:getFullName(), rank = office } or nil
    end
    local faction = FactionManager:factionOf(ship)
    local HomeFleetSystem = require("Modules.Factions.Systems.HomeFleetSystem")
    local group, entry, work = HomeFleetSystem:briefOf(ship)
    local base = entry and work == "anchor" and not ship:get(Factions.CombatAgent) and HomeFleetSystem:baseOf(entry)
    return { captain = person and person:getFullName() or nil, group = group,
        work = base and "At anchor at " .. (nameOf(base.id) or "its base") or workWords(ship, player),
        rank = commander and commander:get(Factions.Admiral) and "Adm." or "Capt.",
        faction = faction and nameOf(faction.id) or nil }
end

return ShipBrief
