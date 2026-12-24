local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local NpcSystem = require("Modules.NPC.Systems.NpcSystem")

--- The fighters a Roc carries (its trait's `launchBays` ability).
---
--- One command sends them out and the same command calls them back. Out, they
--- fly as escorts of the player's ship. They come back whole however hurt
--- they were, and one that is destroyed leaves its bay empty until the ship
--- docks. The ship keeps count of its empty bays (`PlayerShip.baysEmpty`);
--- the fighters themselves are not saved, so a loaded game has them aboard.
---@class (exact) CarrierBays
---@field out NpcRecord[] the fighters now flying
---@field toggle fun(game: Meridian, bays: integer): string|nil, string|nil
---@field recall fun(game: Meridian): integer
---@field refill fun(game: Meridian)
---@field update fun(game: Meridian)
---@field reset fun()
local CarrierBays = { out = {} }

--- A fighter: small and quick, and no match alone for a warship.
local FIGHTER = {
    label = "Fledgling", maxHealth = 620, maxShield = 260, shieldRegen = 10, scale = 0.014,
    sizeClass = "small", archetype = "wraith", offenseTier = 3, maxSpeed = 0.95, accel = 0.42, turnRate = 1.7,
}
local GOLD = { 1.0, 0.82, 0.45 }
local RED = { 1.0, 0.4, 0.3 }

--- Send the fighters out, or call back the ones that are.
---@param game Meridian
---@param bays integer how many the ship carries
---@return string|nil said, string|nil problem
function CarrierBays.toggle(game, bays)
    if #CarrierBays.out > 0 then
        local back = CarrierBays.recall(game)
        return string.format("%d fighter%s back aboard", back, back == 1 and "" or "s")
    end
    local ship, here = PlayerFleet:active(), game:shipPosition()
    if not ship or not here or not game.npcs then return nil, "not here" end
    local ready = bays - (ship.baysEmpty or 0)
    if ready < 1 then return nil, "the bays are empty until you dock" end
    for i = 1, ready do
        local side = i % 2 == 1 and -1 or 1
        local record = game.npcs:spawn("hiredMercenary", { x = here.x + side * 0.6, y = here.y - 0.1, z = here.z },
            730000 + ship.id * 97 + i, FIGHTER)
        if record then
            record.carried = true
            record.label = string.format("%s %d", FIGHTER.label, i)
            if record.labelEntry then record.labelEntry.label = record.label end
            record.assignment = {
                escort = function() return game.npcs and game.npcs.player or nil end,
                nodes = function() return {} end,
                slot = { x = side * 0.5, y = -0.05, z = 0.25 },
            }
            table.insert(CarrierBays.out, record)
        end
    end
    local out = #CarrierBays.out
    if out == 0 then return nil, "no room to launch" end
    return string.format("%d fighter%s away", out, out == 1 and "" or "s")
end

--- Bring every fighter still flying back aboard.
---@param game Meridian
---@return integer count how many came back
function CarrierBays.recall(game)
    local back = 0
    for _, record in ipairs(CarrierBays.out) do
        if game.npcs and NpcSystem:isAlive(record) then
            game.npcs:remove(record, "back in its bay")
            back = back + 1
        end
    end
    CarrierBays.out = {}
    return back
end

--- Docked: the fighters land, and lost ones are replaced.
---@param game Meridian
function CarrierBays.refill(game)
    CarrierBays.recall(game)
    local ship = PlayerFleet:active()
    if not ship or not ship.baysEmpty then return end
    ship.baysEmpty = nil
    game:logMessage("New fighters fill your empty bays.", GOLD)
end

--- Each frame: a fighter shot down leaves its bay empty, and with the ship
--- gone there is nothing to come back to.
---@param game Meridian
function CarrierBays.update(game)
    if #CarrierBays.out == 0 then return end
    if game.playerDead or not game.playerShip or not game.playerShip:isValid() then
        CarrierBays.recall(game)
        return
    end
    for i = #CarrierBays.out, 1, -1 do
        local record = CarrierBays.out[i]
        if NpcSystem:isDead(record) then
            table.remove(CarrierBays.out, i)
            local ship = PlayerFleet:active()
            if ship then ship.baysEmpty = (ship.baysEmpty or 0) + 1 end
            game:logMessage(record.label .. " was destroyed.", RED)
        elseif NpcSystem:isRemoved(record) then
            table.remove(CarrierBays.out, i)
        end
    end
end

--- Another system, or another game: the ships of the last one are gone, and
--- any fighters among them were aboard for the jump.
function CarrierBays.reset() CarrierBays.out = {} end

return CarrierBays
