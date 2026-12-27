-- A building depot at work, for looking at (doc/script/construction.md, "The depot"): starts the default scenario with
-- its economy and has a faction found a station out of its own drones' reach. The hired ship is put at the site at
-- once; it brings the depot and docks at it by itself, and so does a hauler. Pictures: the depot folded, half open, and with
-- crates in its racks, from near and from far, from the star's side and from the other, and the construction ship at
-- it, for its size.
--
--   LTHEORY_DEPOT_SHOTS=<folder> LTHEORY_BACKGROUND=1 ./bin/ltr Testbeds/BuildingDepot

local Physics            = require('Modules.Physics.Components')
local Rendering          = require('Modules.Rendering.Components')
local CelestialObjects   = require('Modules.CelestialObjects.Components')
local Registry           = require('Core.ECS.Registry')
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
local SETTLE, DOCK_S = 40, 900
-- The share of the site's goods that lies there for the last pictures.
local GOODS = 0.18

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

---The site of a faction that has to hire a ship for it.
---@return Entity|nil
local function found()
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        local beside = not FactionManager:isMarauders(faction.entity) and faction.stations[1]
        if beside then
            AccountManager:deposit(AccountManager:accountOf(faction.leader), 1e7, "test")
            local at = bodyOf(beside):getPos()
            for i = 2, 6 do
                local out = units(i * ConstructionConfig.drone.reachM)
                for _, side in ipairs({ 1, -1 }) do
                    local spec = { kind = KIND, beside = beside, owner = faction.leader,
                        position = Position(at.x + side * out, at.y, at.z) }
                    local quote = ConstructionSites.quote(spec)
                    if not quote.why and quote.crew > 0 then return ConstructionSites.found(spec) end
                end
            end
        end
    end
    return nil
end

---The way from a place to the nearest star, whose light falls on what is there.
---@param at Position
---@return Vec3f
local function starward(at)
    local best, least = Vec3f(0, 0, 1), math.huge
    for star in Registry:view(CelestialObjects.Star) do
        local p = star:get(Physics.Transform):getPos()
        local d = p:distance(at)
        if d < least then best, least = Vec3f((p.x - at.x) / d, (p.y - at.y) / d, (p.z - at.z) / d), d end
    end
    return best
end

---Turns the camera on the depot, from the side a hauler is docked at.
---@param metres number How far away
---@param lit boolean From the star's side
---@param across boolean|nil Square to the large berths, else to the line to the site
function BuildingDepot:look(metres, lit, across)
    local hull = bodyOf(self.depot)
    local at, there, up = hull:getPos(), bodyOf(self.site):getPos(), hull:getRot():getUp()
    local sun, high = starward(at), up
    if self.hauler and not across then
        local p = bodyOf(self.hauler):getPos()
        high = Vec3f(p.x - at.x, p.y - at.y, p.z - at.z):normalize()
    end
    local site = Vec3f(there.x - at.x, there.y - at.y, there.z - at.z):normalize()
    local axis = across and up or site
    -- From far, square to the axis, so that neither hull stands before the other; from near, as the light falls.
    local r = units(metres)
    local along = sun:dot(axis) * ((across or r > at:distance(there)) and 1 or 0.3)
    local side = Vec3f(sun.x - axis.x * along, sun.y - axis.y * along, sun.z - axis.z * along)
    side = side:length() > 0.1 and side:normalize() or hull:getRot():getForward()
    local sign = lit and 1 or -1
    local dir = Vec3f(side.x * sign + high.x * 0.4, side.y * sign + high.y * 0.4, side.z * sign + high.z * 0.4)
        :normalize()
    self.player:setOrbitTarget(self.depot, { distance = r, minDistance = r * 0.5, maxDistance = r * 2 })
    self.player:setMode(Enums.CameraMode.Orbit)
    self.player:setOrbitAngles(math.atan2(dir.x, dir.z), math.asin(dir.y))
    self.hudHidden = true
end

---The pictures of the open depot, in turn: name, and how to look.
function BuildingDepot:views()
    local near = ConstructionConfig.depot.radiusM * 3.4
    local apart = bodyOf(self.depot):getPos():distance(bodyOf(self.site):getPos())
    apart = ScaleConfig:toRealMeters(apart, "starSystem")
    local ship = ConstructionSites.shipOf(self.site)
    local length = ship and ScaleConfig:toRealMeters(bodyOf(ship):getBoundingRadius() * 2, "starSystem") or 1000
    return { { "3-near-light", near, true }, { "4-near-shadow", near, false }, { "5-far-light", apart * 2, true },
        { "6-far-shadow", apart * 2, false }, { "7-with-construction-ship", length * 1.8, true, true } }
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
    self:look(ConstructionConfig.depot.radiusM * 3.4, true)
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
    local inventory = self.site:get(Economy.Inventory)
    for _, g in ipairs(self.site:get(Construction.ConstructionSite).goods) do
        InventoryManager:add(inventory, g.item, math.ceil(g.count * GOODS))
    end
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
