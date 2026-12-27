local FrameScheduler = require("Shared.Tools.FrameScheduler")
local PlanetMaterials = require("Shared.Rendering.PlanetMaterials")
local Skybox = require("Shared.Generation.Skybox")

--- The sky of a system the player may go to next, before it is built: a small one (`Skybox.CreateSmall`), made over
--- frames when it is asked for (`want`) and kept until another is. One at a time.
---@class NextSky
---@overload fun(self: NextSky): NextSky class internal
---@overload fun(): NextSky class external
local NextSky = Class("NextSky", function(self)
    self:clear()
end)

-- The seconds a sky that has just been made takes to come up.
local COMES_UP_S = 1.0

---The seed's sky as the player's settings have it now.
---@param seed integer
---@return string
local function keyOf(seed)
    return tostring(seed) .. "|" .. tostring(GameState.render.sky or 0)
end

---Has the sky of `seed` made, unless it is there or on its way.
---@param seed integer
function NextSky:want(seed)
    local key = keyOf(seed)
    if self.key == key then return end
    self:clear()
    self.key = key
    FrameScheduler:spawn("next system's sky", function()
        local clock = TimeStamp.Now()
        local sky = Skybox.CreateSmall(seed)
        -- Another was asked for meanwhile, or none.
        if self.key ~= key then return end
        self.sky, self.view, self.madeAt = sky, sky:view(), Engine:getTime()
        Log.Info("NextSky: made in %.0f ms, over frames", clock:getElapsed() * 1000)
    end)
end

---The sky of `seed` for a shader, and how far it has come up (0..1): an empty one and 0 while it isn't there.
---@param seed integer|nil
---@return TexView view
---@return number shown
function NextSky:of(seed)
    if not seed or not self.view or self.key ~= keyOf(seed) then
        self.none = self.none or PlanetMaterials.emptyClimate():view()
        return self.none, 0
    end
    return self.view, Math.SmoothStep3(Math.Clamp01((Engine:getTime() - self.madeAt) / COMES_UP_S))
end

---Lets go of the sky there is.
function NextSky:clear()
    self.key, self.sky, self.view, self.madeAt = nil, nil, nil, nil
end

return NextSky()
