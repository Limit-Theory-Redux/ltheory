-- A star's flare behind what the scene draws (doc/script/stars.md, "Lens flare"): starts the game into the default
-- scenario with its economy and sets the free camera so that the star stands in the open, behind the player's own hull,
-- half behind its edge and behind a station. Each time the flare's light is measured, drawn alone, with and without
-- the scene's depth: all of it in the open, none behind the hull, a part at its edge, less behind the station. Logs
-- each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Rendering/FlareOcclusionTest
--
--   LTHEORY_FLARE_SHOTS   a folder: each view as the screen shows it, without the depth test and with it

local Scenarios         = require('Config.Scenarios')
local CameraManager     = require('Modules.Cameras.Managers.CameraManager')
local PhysicsComponents = require('Modules.Physics.Components')
local LensFlareSystem   = require('Modules.Rendering.Systems.LensFlareSystem')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local Game              = require('States.App.LTheoryRedux')

---@class FlareOcclusionTest: LimitTheoryRedux
local FlareOcclusionTest = Subclass("FlareOcclusionTest", Game)

local SHOTS = os.getenv('LTHEORY_FLARE_SHOTS')
-- Frames a view is held before it is measured or captured, and frames the whole test may take.
local SETTLE, FRAME_LIMIT = 5, 3600
-- The flare is measured at this share of its strength, so none clips, in a square this wide at the frame's middle.
local SHARE, PROBE = 0.15, 256
-- Steps of the search for a view with the hull's edge across the star.
local SEARCH_STEPS = 24

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
FlareOcclusionTest.autostartScenario = scenario
FlareOcclusionTest.autostartSeed = 1

function FlareOcclusionTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function FlareOcclusionTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("FlareOcclusionTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("FlareOcclusionTest: FAILED: " .. what, ...)
    end
    return ok
end

function FlareOcclusionTest:finish()
    LensFlareSystem.depthHides = true
    Log.Info("FlareOcclusionTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

-- The views: what the camera looks past (`anchor`), how far behind it in its radii, and how far aside.
local views = {
    { name = "open", anchor = "ship", back = 6, aside = 12 },
    { name = "hull", anchor = "ship", back = 6, aside = 0 },
    { name = "edge", anchor = "ship", back = 6, search = true },
    -- A station has gaps: each of these places aside of its middle is tried until most of the star is covered.
    { name = "station", anchor = "station", back = 3, aside = 0, tries = { 0.15, -0.15, 0.35, -0.35, 0.55 } },
}

---Puts the camera on the far side of the view's anchor from the star, looking at the star past it.
---@param view table
function FlareOcclusionTest:pose(view)
    local body = bodyOf(view.anchor == "ship" and self.playerShip or self.station)
    local at, radius = body:getPos(), body:getBoundingRadius()
    local star = self.starEntity:get(PhysicsComponents.Transform):getPos()
    local dir = star:relativeTo(at):normalize()
    local side = dir:cross(Vec3f(0, 1, 0)):normalize()
    local up = side:cross(dir):normalize()
    -- The ship shows the camera its stern, at rest.
    local ship = bodyOf(self.playerShip)
    ship:setRot(Quat.FromLookUp(dir, up))
    ship:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    local back, aside = view.back * radius, (self.aside or view.aside or 0) * radius
    local camera = self.player.controllers[Enums.CameraMode.Free]
    camera:setPosition(Position(at.x - dir.x * back + side.x * aside, at.y - dir.y * back + side.y * aside,
        at.z - dir.z * back + side.z * aside))
    camera:setRotation(Quat.FromLookUp(dir, up))
end

---The flare's light, drawn alone into a texture of its own: the sum of its colours round the frame's middle.
---@param depthHides boolean
---@return number
function FlareOcclusionTest:flareLight(depthHides)
    local w, h = Window:width(), Window:height()
    if not self.target or self.targetW ~= w or self.targetH ~= h then
        self.target, self.targetW, self.targetH = Tex2D.Create(w, h, TexFormat.RGBA8), w, h
        self.passDesc = RenderPassDesc.Create("FlareOcclusionTest")
        self.passDesc:color(0, self.target:mipView(0), LoadOp.Clear, 0, 0, 0, 0)
    end
    LensFlareSystem.depthHides = depthHides
    local pass = Renderer:beginPass(self.passDesc)
    LensFlareSystem:drawStar(self.starEntity, self.occluders, false, SHARE)
    pass:finish()
    LensFlareSystem.depthHides = true
    local bytes = Renderer:readSync(self.target:view(), math.floor((w - PROBE) / 2), math.floor((h - PROBE) / 2),
        PROBE, PROBE, TexFormat.RGBA8)
    bytes:rewind()
    local sum = 0
    for _ = 1, PROBE * PROBE do
        sum = sum + bytes:readU8() + bytes:readU8() + bytes:readU8()
        bytes:readU8()
    end
    return sum
end

---The share of the flare the scene's depth leaves in the view shown.
---@return number
function FlareOcclusionTest:shownShare()
    local open = self:flareLight(false)
    if open <= 0 then return -1 end
    return self:flareLight(true) / open
end

---Moves the view's camera aside until the hull's edge is across the star: bisects between wholly covered and wholly
---open. True once found or given up.
---@param share number
---@return boolean
function FlareOcclusionTest:search(share)
    local s = self.bisect
    if not s then
        s = { low = 0, high = 3, steps = 0 }
        self.bisect = s
        self.aside = 1.5
        return false
    end
    if share > 0.2 and share < 0.8 then return true end
    if share <= 0.2 then s.low = self.aside else s.high = self.aside end
    s.steps = s.steps + 1
    self.aside = (s.low + s.high) / 2
    return s.steps >= SEARCH_STEPS
end

---Measures the view held, and checks it.
---@param view table
---@return boolean done
function FlareOcclusionTest:measure(view)
    local share = self:shownShare()
    if view.search and not self:search(share) then return false end
    if view.tries and share >= 0.5 then
        self.tried = (self.tried or 0) + 1
        self.aside = view.tries[self.tried]
        if self.aside then return false end
    end
    if view.name == "open" then
        self:check(share > 0.98, "in the open the flare shows as without the depth test (%.3f)", share)
    elseif view.name == "hull" then
        self:check(share >= 0 and share < 0.02, "with the hull over the whole disc it is gone (%.3f)", share)
    elseif view.name == "edge" then
        self:check(share > 0.2 and share < 0.8, "with the hull's edge across the disc it is partly there (%.3f)", share)
    else
        self:check(share >= 0 and share < 0.5, "behind a station it is mostly gone (%.3f)", share)
    end
    return true
end

function FlareOcclusionTest:onRender(data)
    Game.onRender(self, data)
    if self.phase ~= "measure" or self.done then return end
    if self:measure(views[self.view]) then
        self.phase, self.held = SHOTS and "before" or "next", 0
    else
        self.phase, self.held = "settle", 0
    end
end

function FlareOcclusionTest:captureTick()
    if self.done or (self.phase ~= "before" and self.phase ~= "after") or self.held < SETTLE then return end
    self:captureSave(string.format("%s/flare-%s-%s.png", SHOTS, views[self.view].name, self.phase))
    self.phase, self.held = self.phase == "before" and "after" or "next", 0
end

function FlareOcclusionTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.playerShip or self.historyTimelapse then return end
    self.frames = (self.frames or 0) + 1
    if self.frames > FRAME_LIMIT then
        self:check(false, "every view in time")
        return self:finish()
    end
    if self.frames < 90 then return end
    if not self.view then
        -- The station nearest the player's ship.
        local here, nearest = bodyOf(self.playerShip):getPos(), math.huge
        for _, station in ipairs(SpawnerSystem:getStations()) do
            local away = bodyOf(station.entity):getPos():distance(here)
            if away < nearest then self.station, nearest = station.entity, away end
        end
        if not self:check(self.station ~= nil and self.starEntity ~= nil, "a station and a star") then
            return self:finish()
        end
        self.view, self.phase, self.held = 1, "settle", 0
        self.hudHidden = true
        self.player:setMode(Enums.CameraMode.Free)
    end
    if self.phase == "next" then
        self.view, self.phase, self.held, self.bisect, self.aside = self.view + 1, "settle", 0, nil, nil
        if not views[self.view] then return self:finish() end
    end
    self:pose(views[self.view])
    LensFlareSystem.depthHides = self.phase ~= "before"
    self.held = self.held + 1
    if self.phase == "settle" and self.held >= SETTLE then self.phase = "measure" end
end

return FlareOcclusionTest
