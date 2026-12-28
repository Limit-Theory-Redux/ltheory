local LightManager = require("Modules.Rendering.Managers.LightManager")

---The light a firing gun throws on what is round its muzzle: a short flash at one place that fades. A battle
---fires hundreds of shots a second, so a flash is no entity but a record here, used again once it is over;
---`PointLightSystem` ages the flashes with the frame and takes them as a light source (`LightManager`).
---@class MuzzleLights
local MuzzleLights = {}

---@class MuzzleLight
---@field owner table The battery whose gun fired
---@field pos Position
---@field color Color|Vec3f
---@field radius gameunit
---@field intensity number
---@field remaining number Seconds left
---@field fadeS number Seconds it fades over at its end (0: it doesn't)
---@field dim number 0..1, what is left of its light

---@type MuzzleLight[] The first `count` are lit; the others are free to use again
local flashes = {}
local count = 0

---@param owner table The battery whose gun fired
---@param x number Where, in world coordinates, like `y` and `z`
---@param y number
---@param z number
---@param light table The weapon's `firingLight`: `intensity`, `duration`, `fadeOutDuration` (the duration when nil)
---@param color Color|Vec3f|nil None: no light
---@param radius gameunit
function MuzzleLights:add(owner, x, y, z, light, color, radius)
    if not color then return end
    LightManager:addLightSource(self)
    count = count + 1
    local flash = flashes[count]
    if not flash then
        flash = { pos = Position() }
        flashes[count] = flash
    end
    flash.owner, flash.color, flash.radius, flash.intensity = owner, color, radius, light.intensity or 1
    flash.pos.x, flash.pos.y, flash.pos.z = x, y, z
    flash.remaining = math.max(0, light.duration or 0)
    flash.fadeS = math.max(0, light.fadeOutDuration or flash.remaining)
    flash.dim = 1
end

---Puts the last lit flash in the place of flash `i`, which is over.
---@param i integer
local function drop(i)
    local flash = flashes[i]
    flash.owner = nil
    flashes[i], flashes[count] = flashes[count], flash
    count = count - 1
end

---Ages the flashes by a frame (`LightManager:addLightSource`).
---@param dt number Seconds
function MuzzleLights:advanceLights(dt)
    for i = count, 1, -1 do
        local flash = flashes[i]
        flash.remaining = flash.remaining - dt
        if flash.remaining <= 0 then
            drop(i)
        elseif flash.fadeS > 0 then
            flash.dim = math.min(1, flash.remaining / flash.fadeS)
        end
    end
end

---@param lights table[]
---@param append function
function MuzzleLights:appendLights(lights, append)
    for i = 1, count do
        local flash = flashes[i]
        append(lights, 0, flash.pos, flash.color, flash.radius, flash.intensity, true, flash.dim, 1, 1)
    end
end

---Puts out the flashes of a battery that goes.
---@param owner table
function MuzzleLights:release(owner)
    for i = count, 1, -1 do
        if flashes[i].owner == owner then drop(i) end
    end
end

---@return integer The flashes lit now
function MuzzleLights:count() return count end

return MuzzleLights
