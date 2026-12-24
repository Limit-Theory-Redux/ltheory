local RockScanLayer = require("Shared.Rendering.RockScanLayer")

---Which rock shows the scan look (`RockScanLayer`), and how far it has come over it: from its near side on as its
---strength goes from 0 to 1. One rock at a time has it.
---@class RockScanLook
local RockScanLook = {}

---@type integer|nil The rock's entity id
local shownId
local shownStrength = 0

---Makes a rock ready to show it.
---@param material Material An `AsteroidProc`
---@param spots Vec3f[] Unit directions in the rock's axes (`YieldComponent:getSpots`)
function RockScanLook.write(material, spots)
    RockScanLayer.write(material, spots)
end

---Draws a rock in the scan look; nil draws none in it.
---@param rock Entity|nil
---@param strength number|nil 0..1
function RockScanLook.show(rock, strength)
    shownId, shownStrength = rock and rock.id or nil, strength or 0
    RockScanLayer.show(shownStrength > 0 and rock or nil)
end

---How far a rock shows the scan look, 0..1.
---@param rock Entity
---@return number
function RockScanLook.shownOn(rock)
    return shownId and rock.id == shownId and shownStrength or 0
end

return RockScanLook
