local Registry             = require("Core.ECS.Registry")
local CoreComponents       = require("Modules.Core.Components")
local NameComponent        = require("Modules.Core.Components.NameComponent")
local ConstructComponents  = require("Modules.Constructs.Components")
local Economy              = require("Modules.Economy.Components")
local Factions             = require("Modules.Factions.Components")
local FactionManager       = require("Modules.Factions.Managers.FactionManager")
local AccountManager       = require("Modules.Economy.Managers.AccountManager")
local InventoryManager     = require("Modules.Economy.Managers.InventoryManager")
local PlayerManager        = require("Modules.Player.Managers.PlayerManager")
local Reputation           = require("Modules.Factions.Managers.Reputation")
local StandingDefs         = require("Shared.Definitions.StandingDefs")
local DiscoveryDefs        = require("Shared.Definitions.DiscoveryDefs")
local Items                = require("Shared.Registries.Items")
local DamageChain          = require("Shared.Helpers.DamageChain")
local ShipFit              = require("Modules.Fitting.ShipFit")
local DevRealms            = require("Shared.Tools.DevRealms")

---What the developer tools change about the player, their target and what they know. Each call says what it did, for
---the Debug menu's lower edge.
---@class DevCheats
local DevCheats = {}

-- The standing each level of `StandingDefs.levels` is set to, from the bottom.
local STANDINGS = { -0.8, -0.4, 0, 0.4, 0.8 }
-- What "as much as fits" adds to a hold without an end.
local MOST_UNITS = 10000

---What an entity is called.
---@param entity Entity
---@return string
function DevCheats.nameOf(entity)
    local name = entity:get(NameComponent)
    return name and name:getName() or tostring(entity)
end

---@param amount integer
---@return string
function DevCheats.addMoney(amount)
    local player = PlayerManager:getPlayer()
    if not AccountManager:deposit(AccountManager:accountOf(player), amount, "developer tools") then
        return "You have no account"
    end
    return string.format("Added %d credits: you have %d", amount, math.floor(PlayerManager:credits()))
end

---Puts goods into the hold of the player's ship, as far as they fit.
---@param item ItemDefinition
---@param units integer|nil Nil: as many as fit
---@return string
function DevCheats.addGoods(item, units)
    local ship = PlayerManager:getShip()
    local hold = ship and ship:get(Economy.Inventory)
    if not hold then return "Your ship has no hold" end
    local added = math.min(units or MOST_UNITS, InventoryManager:getRoomFor(hold, item.id))
    if added <= 0 or not InventoryManager:add(hold, item.id, added) then
        return Items:displayName(item.id) .. " doesn't fit in your hold"
    end
    return string.format("Added %d %s to your hold", added, Items:displayName(item.id))
end

---The place of the player's trust with a realm in `StandingDefs.levels`; nil for a realm that keeps none.
---@param entry SpawnedFaction
---@return integer|nil
function DevCheats.trustOf(entry)
    local level, _, history = Reputation:levelAt(entry.leader)
    if not history then return nil end
    local _, rank = StandingDefs.named(level.name)
    return rank
end

---Sets the player's trust with a realm to a level.
---@param entry SpawnedFaction
---@param rank integer Its place in `StandingDefs.levels`
---@return string
function DevCheats.setTrust(entry, rank)
    local name = DevRealms.nameOf(entry)
    local _, standing, history = Reputation:levelAt(entry.leader)
    if not history then return name .. " keeps no trust in anyone" end
    Reputation:raise(entry.leader, STANDINGS[rank] - standing)
    return string.format("Your trust with %s: %s", name, StandingDefs.levels[rank].name)
end

---Whether a realm has a bounty on the player.
---@param entry SpawnedFaction
---@return boolean
function DevCheats.isWantedBy(entry)
    local _, row = Reputation:statusAt(entry.leader)
    return row ~= nil and row.bounty > 0
end

---Ends a realm's bounty on the player, unpaid; its ships after the one they fly let it go, as a hunt called off does.
---@param entry SpawnedFaction
---@return string
function DevCheats.endBounty(entry)
    local _, _, key = Reputation:realmOf(entry.leader)
    require("Modules.Factions.Systems.LawSystem"):giveUp("player", key)
    local ship = PlayerManager:getShip()
    for hunter, combat in Registry:view(Factions.CombatAgent) do
        if ship and combat.forcedTarget == ship.id
            and FactionManager:sameRealm(FactionManager:factionOf(hunter), entry.entity) then
            combat.forcedTarget = nil
        end
    end
    return DevRealms.nameOf(entry) .. " no longer wants you"
end

---Whether something has a hull that can be repaired, damaged and destroyed.
---@param entity Entity|nil
---@return boolean
function DevCheats.hasHull(entity)
    local health = entity and Registry:hasEntity(entity) and entity:get(CoreComponents.Health)
    return health ~= nil and health ~= false and not health:isDestroyed()
end

---Mends its modules and fills hull, armor and shield. The shield of a generator that was broken charges once that runs.
---@param entity Entity
---@return string
function DevCheats.repair(entity)
    if not DevCheats.hasHull(entity) then return "Nothing to repair" end
    local health, defense = entity:get(CoreComponents.Health), entity:get(ConstructComponents.Defense)
    health:setCurrentHealth(health:getMaxHealth())
    ShipFit.repairModules(entity, 1)
    if defense then
        defense:repairArmor(defense:getMaxArmor())
        defense:setCurrentShield(defense:getMaxShield())
    end
    return "Repaired " .. DevCheats.nameOf(entity)
end

---Takes a share of all something can take, through its shield and armor as a hit does; from 1 on it is destroyed.
---@param entity Entity
---@param share number
---@return string
function DevCheats.damage(entity, share)
    if not DevCheats.hasHull(entity) then return "Nothing to damage" end
    local health, defense = entity:get(CoreComponents.Health), entity:get(ConstructComponents.Defense)
    local all = health:getMaxHealth() + (defense and defense:getMaxArmor() + defense:getMaxShield() or 0)
    DamageChain.deal(entity, all * share)
    if health:isDestroyed() then return "Destroyed " .. DevCheats.nameOf(entity) end
    return string.format("Damaged %s: hull at %d %%", DevCheats.nameOf(entity),
        math.ceil(health:getCurrentHealth() / health:getMaxHealth() * 100))
end

---@param entity Entity
---@return boolean
local function isPlayersShip(entity)
    return entity == PlayerManager:getShip()
end

---Whether no damage reaches the ship the player flies.
---@return boolean
function DevCheats.isSafe()
    return DamageChain.spares == isPlayersShip
end

---@param on boolean
---@return string
function DevCheats.setSafe(on)
    DamageChain.spares = on and isPlayersShip or nil
    return on and "Nothing damages the ship you fly now" or "Your ship takes damage again"
end

---Whether the game has anything left to find: with discovery off everything shows already.
---@return boolean
function DevCheats.canReveal()
    return require("Modules.Discovery.Managers.Knowledge"):enabled()
end

---Shows everything in the system on the map, as surveyed.
---@return string
function DevCheats.revealSystem()
    if not DevCheats.canReveal() then return "This game shows everything already" end
    local DiscoverySystem = require("Modules.Discovery.Systems.DiscoverySystem")
    DiscoverySystem:refresh()
    local shown = 0
    for _, thing in ipairs(DiscoverySystem.things) do
        if DiscoverySystem:learn(thing, DiscoveryDefs.Level.Surveyed, "told") then shown = shown + 1 end
    end
    require("Modules.Discovery.Managers.Atlas"):noteScanned()
    return string.format("The map shows all %d things in this system, %d of them new", #DiscoverySystem.things, shown)
end

return DevCheats
