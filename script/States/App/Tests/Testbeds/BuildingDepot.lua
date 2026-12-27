-- A building depot at work, for looking at (doc/script/construction.md, "The depot"): starts the default scenario with
-- its economy and has a faction found a station out of its own drones' reach. The hired ship is put at the site at
-- once; it brings the depot and docks at it by itself, and so does a hauler. Pictures: the depot folded, half open, and
-- open with empty and with full racks, from near and from far, with the star behind the camera and before it, and with
-- the construction ship and the site, for its size.
--
--   LTHEORY_DEPOT_SHOTS=<folder> LTHEORY_BACKGROUND=1 ./bin/ltr Testbeds/BuildingDepot

local Physics            = require('Modules.Physics.Components')
local Rendering          = require('Modules.Rendering.Components')
local CelestialObjects   = require('Modules.CelestialObjects.Components')
local Registry           = require('Core.ECS.Registry')
local RenderCoreSystem   = require('Modules.Rendering.Systems.RenderCoreSystem')
local Construction       = require('Modules.Construction.Components')
local ConstructionConfig = require('Config.Economy.ConstructionConfig')
local ConstructionSites  = require('Modules.Construction.Managers.ConstructionSites')
local Contractors        = require('Modules.Construction.Managers.Contractors')
local Depots             = require('Modules.Construction.Managers.Depots')
local DockingSystem      = require('Modules.Docking.Systems.DockingSystem')
local BerthGuideSystem   = require('Modules.Docking.Systems.BerthGuideSystem')
local AccountManager     = require('Modules.Economy.Managers.AccountManager')
local InventoryManager   = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem  = require('Modules.Economy.Systems.MarketplaceSystem')
local Economy            = require('Modules.Economy.Components')
local FactionManager     = require('Modules.Factions.Managers.FactionManager')
local SpawnerSystem      = require('Modules.Spawning.Systems.SpawnerSystem')
local WeatherSystem      = require('Modules.Weather.Systems.WeatherSystem')
local ScaleConfig        = require('Config.Gen.UniverseScaleConfig')
local Scenarios          = require('Config.Scenarios')
local SimPacing          = require('States.App.Tests.Support.SimPacing')
local Game               = require('States.App.LTheoryRedux')

---@class BuildingDepotTestbed: LimitTheoryRedux
local BuildingDepot = Subclass("BuildingDepotTestbed", Game)

local SHOTS = os.getenv('LTHEORY_DEPOT_SHOTS')
local KIND, TIME_SCALE = "PowerPlant", 8
-- Frames a view settles before its picture, and simulated seconds the ships may take to dock.
local SETTLE, DOCK_S = 60, 900
-- The share of the site's goods that lies there for the last pictures: its racks are full.
local GOODS = ConstructionConfig.depot.fullShare

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
BuildingDepot.autostartScenario = scenario
BuildingDepot.autostartSeed = 1

---@return RigidBody
local function bodyOf(entity)
    return entity:get(Physics.RigidBody):getRigidBody()
end

---@param metres number
---@return number
local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

function BuildingDepot:onInit()
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
    GameState.ui.stationView = false
    if SHOTS then self.captureMode = true end
end

function BuildingDepot:onSim(data)
    if self.pacing.maxScale > 1 then self.pacing:fit(data:deltaTime()) end
    Game.onSim(self, data)
end

---@param scale number Simulated seconds a second
function BuildingDepot:pace(scale)
    self.pacing.maxScale = scale
    self.pacing:start()
end

function BuildingDepot:captureTick()
    if not self.shot then return end
    self:captureSave(string.format("%s/%s.png", SHOTS, self.shot))
    self.shot = nil
end

---The way to the star whose light falls on the hulls.
---@return Vec3f
local function sunward()
    local light = RenderCoreSystem.directionalLights and RenderCoreSystem.directionalLights[1]
    return light and Vec3f(-light.dir.x, -light.dir.y, -light.dir.z):normalize() or Vec3f(0, 0, 1)
end

---Whether no planet or moon stands between a place and the star.
---@param at Position
---@return boolean
local function inSunlight(at)
    local sun = sunward()
    for _, kind in ipairs({ CelestialObjects.Planet, CelestialObjects.Moon }) do
        for body in Registry:view(kind) do
            local transform = body:get(Physics.Transform)
            local p, radius = transform:getPos(), transform:getScale() * 1.1
            local x, y, z = p.x - at.x, p.y - at.y, p.z - at.z
            local along = x * sun.x + y * sun.y + z * sun.z
            if along > 0 and x * x + y * y + z * z - along * along < radius * radius then return false end
        end
    end
    return true
end

---The site of a faction that has to hire a ship for it, in the light of the star.
---@return Entity|nil
local function found()
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        local stations = not FactionManager:isMarauders(faction.entity) and faction.stations or {}
        if #stations > 0 then AccountManager:deposit(AccountManager:accountOf(faction.leader), 1e7, "test") end
        for _, beside in ipairs(stations) do
            local at = bodyOf(beside):getPos()
            for i = 2, 6 do
                local out = units(i * ConstructionConfig.drone.reachM)
                for _, side in ipairs({ 1, -1 }) do
                    local spec = { kind = KIND, beside = beside, owner = faction.leader,
                        position = Position(at.x + side * out, at.y, at.z) }
                    local quote = inSunlight(spec.position) and ConstructionSites.quote(spec)
                    if quote and not quote.why and quote.crew > 0 then return ConstructionSites.found(spec) end
                end
            end
        end
    end
    return nil
end

---The direction from one hull to another.
---@return Vec3f
local function towards(from, to)
    local a, b = bodyOf(from):getPos(), bodyOf(to):getPos()
    return Vec3f(b.x - a.x, b.y - a.y, b.z - a.z):normalize()
end

---`v` with `share` of what it has along the unit vector `axis` taken away.
local function without(v, axis, share)
    local along = v:dot(axis) * share
    return Vec3f(v.x - axis.x * along, v.y - axis.y * along, v.z - axis.z * along)
end

---Turns the camera on the depot.
---@param metres number How far away
---@param lit boolean With the star behind the camera, else before it
---@param axis Vec3f|nil More from the side of this, so that what lies along it stands side by side
function BuildingDepot:look(metres, lit, axis)
    local dir, sign = sunward(), lit and 1 or -1
    dir = Vec3f(dir.x * sign, dir.y * sign, dir.z * sign)
    -- A little from where the hauler docks.
    if self.hauler and not axis then
        local way = towards(self.depot, self.hauler)
        dir = Vec3f(dir.x + way.x * 0.35, dir.y + way.y * 0.35, dir.z + way.z * 0.35):normalize()
    end
    if axis then dir = without(dir, axis, 0.7) end
    -- Not in or behind the construction ship.
    local ship = not axis and ConstructionSites.shipOf(self.site)
    if ship then
        local way = towards(self.depot, ship)
        local along = dir:dot(way)
        if along > 0.4 then dir = without(dir, way, 1 - 0.4 / along) end
    end
    dir = dir:length() > 0.1 and dir:normalize() or bodyOf(self.depot):getRot():getForward()
    local r = units(metres)
    self.player:setOrbitTarget(self.depot, { distance = r, minDistance = r * 0.5, maxDistance = r * 2 })
    self.player:setMode(Enums.CameraMode.Orbit)
    self.player:setOrbitAngles(math.atan2(dir.x, dir.z), math.asin(math.max(-1, math.min(1, dir.y))))
    self.hudHidden = true
end

-- How far the camera stands off for the near pictures: the depot fills about half of the picture's height.
local NEAR_M = ConstructionConfig.depot.radiusM * 1.9

---The pictures of the open depot, in turn: name, how to look, and the share of the site's goods that lies there.
function BuildingDepot:views()
    local apart = bodyOf(self.depot):getPos():distance(bodyOf(self.site):getPos())
    apart = ScaleConfig:toRealMeters(apart, "starSystem")
    local ship = ConstructionSites.shipOf(self.site)
    local length = ship and ScaleConfig:toRealMeters(bodyOf(ship):getBoundingRadius() * 2, "starSystem") or 1000
    local site, up = towards(self.depot, self.site), bodyOf(self.depot):getRot():getUp()
    return { { "3-near-light", NEAR_M, true, nil, 0 }, { "4-near-shadow", NEAR_M, false, nil, 0 },
        { "5-far-light", apart * 2, true, site, GOODS }, { "6-far-shadow", apart * 2, false, site, GOODS },
        { "7-with-construction-ship", length * 1.8, true, up, GOODS }, { "8-near-goods", NEAR_M, true, nil, GOODS } }
end

---Has a share of the site's goods lie at the depot, all else built in.
---@param share number
function BuildingDepot:stock(share)
    local site, inventory = self.site, self.site:get(Economy.Inventory)
    local data = site:get(Construction.ConstructionSite)
    if share > 0 and not self.stocked then
        self.stocked = true
        for _, g in ipairs(data.goods) do InventoryManager:add(inventory, g.item, math.ceil(g.count * share)) end
    end
    local state = ConstructionSites.stateOf(site)
    data.built = math.max(0, state.delivered - share * state.total)
    Depots.fill(site, state.delivered - data.built, state.total)
end

function BuildingDepot:go(step)
    self.step, self.frames = step, 0
end

local steps = {}

function steps.start(self)
    if self.frames < 60 or #SpawnerSystem:getStations() == 0 then return end
    self.site = found()
    if not self.site then
        Log.Error("BuildingDepot: no faction could found a station")
        self.done = true
        return self:quit(Core.ExitCode.Failure)
    end
    -- The player's ship stays near, so that what is here is drawn, and out of the pictures.
    local at, body = bodyOf(self.site):getPos(), bodyOf(self.playerShip)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    body:setPos(Position(at.x, at.y - units(9000), at.z))
    self:go("coming")
end

function steps.coming(self)
    local ship, contract = ConstructionSites.shipOf(self.site)
    if ship and contract.state == "coming" then Contractors.park(ship, contract) end
    self.depot = Depots.of(self.site)
    if not self.depot then return end
    self:pace(1)
    self:look(NEAR_M, true)
    self:go("folded")
end

function steps.folded(self)
    if self.frames < SETTLE then return end
    self.shot = "1-folded"
    self:pace(TIME_SCALE)
    self:go("unfolding")
end

function steps.unfolding(self)
    local open = self.depot:get(Construction.Depot):getUnfolded(MarketplaceSystem:now())
    if open >= 0.5 and not self.half then
        self.half, self.shot = true, "2-unfolding"
    end
    if not Depots.isOpen(self.depot) then return end
    local at, out = bodyOf(self.depot):getPos(), bodyOf(self.depot):getRot():getForward()
    local far = units(3000)
    self.hauler = SpawnerSystem:spawnAgent({ kind = "Hauler", economy = false,
        position = Position(at.x + out.x * far, at.y + out.y * far, at.z + out.z * far) })
    self.since = MarketplaceSystem:now()
    self:go("docking")
end

function steps.docking(self)
    if not self.asked then self.asked = DockingSystem:requestDock(self.hauler, self.depot, true, true) end
    local ship = ConstructionSites.shipOf(self.site)
    local docked = DockingSystem:isDocked(self.hauler)
    local works = ship ~= nil and DockingSystem:isDocked(ship)
    local waited = MarketplaceSystem:now() - self.since
    if not (docked and works) and waited < DOCK_S then return end
    Log.Info("BuildingDepot: after %.0f s the hauler is %s and the construction ship %s", waited,
        docked and "docked" or "NOT docked", works and "docked" or "NOT docked")
    self:pace(1)
    self.pictures, self.at = self:views(), 0
    self:go("pictures")
end

function steps.pictures(self)
    if self.frames == 1 then
        self.at = self.at + 1
        local view = self.pictures[self.at]
        if not view then
            Log.Info("BuildingDepot: %d pictures, the racks %.0f %% full", self.at + 1,
                100 * self.depot:get(Construction.Depot).filled)
            self.done = true
            return self:quit(Core.ExitCode.Success)
        end
        self:stock(view[5])
        self:look(view[2], view[3], view[4])
    elseif self.frames == SETTLE * 2 then
        self.shot = self.pictures[self.at][1]
    elseif self.frames > SETTLE * 2 + 3 then
        self.frames = 0
    end
end

---@param data EventData
function BuildingDepot:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    if self.done or not self.playerShip or self.loadJob then return end
    -- No storms and no holograms before the hull.
    WeatherSystem.enabled = false
    local drawer = BerthGuideSystem.drawer
    if drawer and drawer:get(Rendering.Render) then drawer:remove(Rendering.Render) end
    self.frames = (self.frames or 0) + 1
    steps[self.step or "start"](self)
end

return BuildingDepot
