-- The name of one of the player's ships, to type over (`TextField`): what is typed renames the ship
-- (`PlayerFleet:rename`), and the top strip says so.

local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local TextField = require("UI.HmGui.Views.Gameplay.Docked.TextField")

---@class DockedShipName
---@field field DockedTextField
---@field width number
---@field height number
local ShipName = {}
ShipName.__index = ShipName

---@param options { size: number, width: number, height: number }
---@return DockedShipName
function ShipName.new(options)
    return setmetatable({ field = TextField.new({ size = options.size, most = PlayerFleet.NAME_LENGTH }),
        width = options.width, height = options.height }, ShipName)
end

---Draws the ship's name.
---@param ctx DockedContext
---@param ship Entity
---@param name string What the ship is called now
function ShipName:draw(ctx, ship, name)
    self.field:draw({
        key = ship.id, text = name, width = self.width, height = self.height,
        commit = function(text)
            -- Left as it was: a ship without a name of its own doesn't take what it is shown as.
            if text == name then return end
            local new = PlayerFleet:rename(ship, text)
            if new and new ~= name then ctx.notify(string.format("%s is now called %s.", name, new)) end
        end,
    })
end

return ShipName
