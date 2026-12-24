---The scan look of a rock: its ground dark, its veins glowing (`asScanLight` in
---include/asteroid_surface.glsl), brighter where a mining laser takes more. One rock at a time has it,
---drawn over it from its near side on as its strength goes from 0 to 1. The rock's material
---(`Materials.AsteroidProc`) asks for the strength each time it draws.
---@class RockScanLook
local RockScanLook = {}

-- The shader's `scanSpots`.
local MOST_SPOTS = 24

---@type integer|nil The rock's entity id
local shownId
local shownStrength = 0

---Writes the places a deposit is worked from into its rock's material.
---@param material Material An `AsteroidProc`
---@param spots Vec3f[] Unit directions in the rock's axes (`YieldComponent:getSpots`)
function RockScanLook.write(material, spots)
    local p = material:params()
    local n = math.min(#spots, MOST_SPOTS)
    for i = 1, n do
        local at, spot = (i - 1) * 4, spots[i]
        p.scanSpots[at], p.scanSpots[at + 1], p.scanSpots[at + 2] = spot.x, spot.y, spot.z
    end
    p.scan.x, p.scan.y = n, Config.game.mining.veinCos
    material:commit()
end

---Draws a rock in the scan look; nil draws none in it.
---@param rock Entity|nil
---@param strength number|nil 0..1
function RockScanLook.show(rock, strength)
    shownId, shownStrength = rock and rock.id or nil, strength or 0
end

---How far a rock shows the scan look, 0..1.
---@param rock Entity
---@return number
function RockScanLook.shownOn(rock)
    return shownId and rock.id == shownId and shownStrength or 0
end

return RockScanLook
