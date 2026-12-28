-- The button that has one of the player's ships mended where it is docked (`ShipRepair`): the price on it, then the
-- time left while the work goes on, which a click ends. Nothing for a ship that is whole or in space.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local ShipRepair = require("Modules.Docking.Managers.ShipRepair")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local EntityName = require("Shared.Helpers.EntityName")
local Items = require("Shared.Registries.Items")

local RepairButton = {}

---The metal of the player's own a repair uses, in words: "5 Steel and 8 Structural Alloy"; nil for none.
---@param quote RepairQuote
---@return string|nil
local function ownMetal(quote)
    local parts = {}
    for _, metal in ipairs(quote.metals) do
        if metal.own > 0 then
            parts[#parts + 1] = string.format("%d %s", math.ceil(metal.own), Items:displayName(metal.item))
        end
    end
    return #parts > 0 and table.concat(parts, " and ") or nil
end

---@param ship Entity
---@return boolean Whether the button has something to show
function RepairButton.has(ship)
    return ShipRepair:isMending(ship) or ShipRepair:offer(ship) ~= nil
end

---@param ctx DockedContext
---@param ship Entity
---@param width number
---@param height number
---@param size number The text's
function RepairButton.draw(ctx, ship, width, height, size)
    if ShipRepair:isMending(ship) then
        local title = string.format("STOP, %d S LEFT", math.ceil(ShipRepair:secondsLeft(ship)))
        if Style.button(title, width, height, Style.Button.Plain, size) then ShipRepair:stop(ship) end
        return
    end
    local quote, station = ShipRepair:offer(ship)
    if not quote then return end
    local credits = PlayerManager:credits()
    local can = quote.total == 0 or credits >= 1
    local title = string.format("REPAIR, %s CR", Style.thousands(quote.total))
    if not Style.button(title, width, height, can and Style.Button.Primary or Style.Button.Off, size) then return end
    if not ShipRepair:begin(ship) then return end
    local text = string.format("Under repair at %s: %d s.", EntityName.within(station, "the station"),
        math.ceil(quote.seconds))
    local own = ownMetal(quote)
    if own then text = text .. string.format(" It uses %s of yours.", own) end
    if credits < quote.total then text = text .. " Your credits pay for a part of it." end
    ctx.notify(text)
end

return RepairButton
