local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---How large a weapon's effects are for the size of the gun they leave. A visual's sizes are authored for a gun
---of `REFERENCE` (a turret's scale: its ring's half width is 0.95 of it); a fighter's gun is a fifth of that, a
---battleship's heavy one five times.
local GunSize = {}

local REFERENCE = ScaleConfig:toGameUnits(4, "starSystem")
-- A mining laser's emitter against its ship's radius: what a turret is on a hull at the most.
local EMITTER_SHARE = 0.05

---A beam's width against its visual's: a smaller gun's is thinner as the gun is, a larger one's thicker by the
---square root of it, so a capital gun's beam is heavy and no wall of light.
---@param scale number|nil The gun's scale, in game units (nil: as authored)
---@return number
function GunSize.beam(scale)
    if not scale then return 1 end
    local share = scale / REFERENCE
    return share < 1 and share or math.sqrt(share)
end

---How wide a gun's shots glow and how far its lights reach, against their visual's: less for a smaller gun, by
---the square root (they are seen and light up what is round them well past the barrel), never more.
---@param scale number|nil The gun's scale, in game units (nil: as authored)
---@return number
function GunSize.glow(scale)
    return scale and math.min(1, math.sqrt(scale / REFERENCE)) or 1
end

---The size of the emitter a ship of a radius fires its mining laser from, as a gun's scale.
---@param radius number The ship's, in game units
---@return number
function GunSize.emitterOf(radius)
    return radius * EMITTER_SHARE
end

return GunSize
