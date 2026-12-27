local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local EntityName = require("Shared.Helpers.EntityName")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local SurrenderSystem = require("Modules.Factions.Systems.SurrenderSystem")
local PlayerAim = require("Modules.Player.Managers.PlayerAim")
local PlayerCalls = require("Modules.Player.Managers.PlayerCalls")

-- Design: doc/script/surrender.md. What the player can say in a fight (`PlayerCalls`): give in to a demand,
-- take over a ship that gave up, and demand of their target what it has.

---@param a Entity
---@param b Entity
---@return number metres
local function metresBetween(a, b)
    return EntityPosition.Get(a):distance(EntityPosition.Get(b)) / ScaleConfig:toGameUnits(1, "starSystem")
end

---Someone demands something of the player.
---@param ship Entity
---@return PlayerCall|nil
local function giveUp(ship)
    local asked = SurrenderSystem.byShip[ship.id]
    if not asked or asked.stage ~= "asked" then return nil end
    return {
        id = "giveUp", warn = true, verb = "give in",
        text = string.format("%s wants %s", EntityName.of(Registry:alive(asked.victor), "A ship"),
            SurrenderSystem.termsText(asked.what, asked.price)),
        value = string.format("%d s", math.max(0, math.ceil(asked.untilTime - MarketplaceSystem:now()))),
        run = function() return SurrenderSystem:playerGivesUp() end,
    }
end

---The nearest ship that gave itself up to the player and is close enough to be taken over.
---@param ship Entity
---@return PlayerCall|nil
local function takeOver(ship)
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    local best, bestD = nil, math.huge
    for _, surrender in ipairs(SurrenderSystem.list) do
        local prize = surrender.stage == "waiting" and player and surrender.owner == player.id
            and Registry:alive(surrender.ship)
        local d = prize and metresBetween(prize, ship) - SurrenderSystem:reachOf(prize, ship)
        if d and d <= SurrenderSystem.boardM and d < bestD then best, bestD = prize, d end
    end
    if not best then return nil end
    return {
        id = "takeOver", text = EntityName.of(best, "A ship") .. " has given up", verb = "take it over",
        run = function() return SurrenderSystem:capture(best, ship) end,
    }
end

---The player's target, once their side has hit it: what it can be asked for.
---@param ship Entity
---@return PlayerCall|nil
local function demand(ship)
    local target, now = PlayerAim:getPicked(), MarketplaceSystem:now()
    local hitAt = target and SurrenderSystem.playerHitAt[target.id]
    if not hitAt or now - hitAt > SurrenderSystem.hitS or SurrenderSystem.byShip[target.id]
        or now < (SurrenderSystem.askAt[target.id] or 0) or metresBetween(target, ship) > SurrenderSystem.demandM
        or not SurrenderSystem:canGiveUp(target) or not SurrenderSystem:mayDemand(ship, target) then
        return nil
    end
    local what, price = SurrenderSystem:termsFor(target)
    if not what then return nil end
    local terms = what == "credits" and string.format("%d credits", price) or "its " .. what
    return {
        id = "demand", text = EntityName.of(target, "The ship"), verb = "demand " .. terms,
        run = function() return SurrenderSystem:demand(ship, target) ~= nil end,
    }
end

PlayerCalls:addSource(1, giveUp)
PlayerCalls:addSource(2, takeOver)
PlayerCalls:addSource(5, demand)

return PlayerCalls
