-- A cloaked player and a ship that is after it, in a running game (doc/script/fitting.md, "Cloaks"): starts the
-- Galaxy scenario with a history and, out in space, has a fighter that the player shot at fight back:
-- - from some kilometres off it stays after the player as long as the player has no cloak on;
-- - the cloak key switches on the cloak in the player's free slot: a few seconds later the fighter has let the
--   player go, its guns too, while the capacitor drains;
-- - close by it finds the player again, and further off loses it once more;
-- - a shot of the player's own guns ends the cloak, and the fighter is after the player at once;
-- - the key doesn't start the cloak again so soon, and says how long it takes.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/CloakedFightTest
local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local ShipActions = require('Input.ActionBindings.ShipActions')
local ConstructComponents = require('Modules.Constructs.Components')
local CloakSystem = require('Modules.Constructs.Systems.CloakSystem')
local WeaponSystem = require('Modules.Constructs.Systems.WeaponSystem')
local CoreComponents = require('Modules.Core.Components')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local Fitting = require('Modules.Fitting')
local FittingData = require('Modules.Fitting.FittingData')
local ShipModule = require('Modules.Fitting.ShipModule')
local PhysicsComponents = require('Modules.Physics.Components')
local Presence = require('Modules.Presence')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local CloakDefs = require('Shared.Definitions.CloakDefs')
local CombatEvents = require('Shared.Helpers.CombatEvents')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local InGame = require('UI.HmGui.Views.Gameplay.InGame')
local Game = require('States.App.LTheoryRedux')

---@class CloakedFightTest: LimitTheoryRedux
local CloakedFightTest = Subclass("CloakedFightTest", Game)

-- Seconds a step may take, and how far off the fighter is kept, in metres: out of finding range, and well in it.
local STEP_S, FAR_M, CLOSE_M = 60, 15000, 800
-- Real seconds for all of it, from the start of loading: the steps' own clock stands still until the game runs.
local LIMIT_S = 240
-- Seconds a captain has to lose or find a ship: it looks every two.
local DECIDE_S = 5
local DESIGN = "cloak-sm-heat"

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1 -- without an economy there is no history, and no faction to pick
CloakedFightTest.autostartScenario = scenario
CloakedFightTest.autostartSeed = 7

function CloakedFightTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("CloakedFightTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("CloakedFightTest: FAILED: " .. what, ...)
    end
    return ok
end

function CloakedFightTest:finish()
    self.done = true
    ShipActions.Cloak.isPressed, InGame.notice = nil, self.notice or InGame.notice
    Log.Info("CloakedFightTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function CloakedFightTest:go(step)
    Log.Info("CloakedFightTest: step %s", step)
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function CloakedFightTest:elapsed() return MarketplaceSystem:now() - (self.stepStart or MarketplaceSystem:now()) end

---A faction here that is neutral to the player, sworn to no one, with a leader.
local function pickFaction()
    local best
    for _, entry in pairs(LiveHistory.liveOf) do
        if entry.entity and entry.leader and not FactionManager:isMarauders(entry.entity)
            and not FactionManager:liegeOf(entry.entity) and (not best or entry.entity.id < best.entity.id) then
            best = entry
        end
    end
    return best
end

---@param ship Entity
---@param at Position
local function place(ship, at)
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---@param ship Entity
local function toughen(ship)
    local health = ship:get(CoreComponents.Health)
    health:setMaxHealth(1e8)
    health:setCurrentHealth(1e8)
end

---Holds the fighter at a distance from the player, whatever it wants to fly.
---@param m number Metres
function CloakedFightTest:hold(m)
    place(self.playerShip, self.at)
    place(self.fighter, Position(self.at.x + ScaleConfig:toGameUnits(m, "starSystem"), self.at.y, self.at.z))
end

---Whether the fighter's captain is after the player, and whether its guns are.
---@return boolean captain
---@return boolean guns
function CloakedFightTest:hunted()
    local guns, battery = false, Presence.DormantShips:batteryOf(self.fighter)
    for _, record in ipairs(battery and battery.targetCandidates or {}) do
        guns = guns or record.id == self.playerShip.id
    end
    return self.fighter:get(Factions.CombatAgent).target == self.playerShip.id, guns
end

---Presses the cloak key for the next frame.
function CloakedFightTest:pressCloak() self.pressed = true end

local steps = {}

function steps.start(self)
    if not LiveHistory.system or not LiveHistory:model() then return end
    local entry = pickFaction()
    if not self:check(entry ~= nil, "a faction neutral to the player is here") then return self:finish() end
    -- Away from everyone else's guns.
    local from = EntityPosition.Get(self.playerShip)
    self.at = Position(from.x, from.y + ScaleConfig:toGameUnits(3e6, "starSystem"), from.z)
    toughen(self.playerShip)
    local spot = Position(self.at.x + ScaleConfig:toGameUnits(FAR_M, "starSystem"), self.at.y, self.at.z)
    self.fighter = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = entry.leader, economy = false,
        position = spot })
    toughen(self.fighter)
    self.fighter:add(Factions.CombatAgent(Enums.CombatTask.Patrol, { spot, self.at }))
    local slots = self.playerShip:get(Fitting.Components.Slots)
    for _, slot in ipairs(slots:getSlots()) do
        if slot.type == "free" then
            self.fitted = Fitting.ShipFit.fit(self.playerShip, slot.id,
                ShipModule.create(FittingData.get().designs[DESIGN]))
        end
    end
    self:check(self.fitted == true, "the cloak goes into the player's free slot")
    -- The key, as the game reads it.
    ShipActions.Cloak.isPressed = function()
        local pressed = self.pressed
        self.pressed = nil
        return pressed == true
    end
    self.notice = InGame.notice
    InGame.notice = function(view, text)
        if text:find("cloak") then self.told = text end
        return self.notice(view, text)
    end
    self:go("provoke")
end

function steps.provoke(self)
    if self:elapsed() < 1 then return end
    local _, law = LawSystem:realmOf(self.fighter)
    for _ = 1, law.toleranceHits + 1 do DamageEvents:report(self.fighter.id, self.playerShip, 5) end
    self:check(FactionManager:defends(self.fighter, self.playerShip), "shot at, the fighter defends itself")
    self:go("hunted")
end

function steps.hunted(self)
    if self:elapsed() < DECIDE_S then return end
    local captain, guns = self:hunted()
    self:check(captain and guns, "from %d km off it is after the player: captain %s, guns %s", FAR_M / 1000,
        tostring(captain), tostring(guns))
    self:pressCloak()
    self:go("cloaked")
end

function steps.cloaked(self)
    if self:elapsed() < CloakDefs.holdS + DECIDE_S then return end
    local cloak = CloakSystem:of(self.playerShip.id)
    if not self:check(cloak ~= nil, "the key switched the cloak on") then return self:finish() end
    local captain, guns = self:hunted()
    self:check(not captain and not guns, "it has lost the player: captain %s, guns %s (found within %.1f km)",
        tostring(captain), tostring(guns), ScaleConfig:toRealMeters(cloak.foundWithin, "starSystem") / 1000)
    self.charge = self.playerShip:get(ConstructComponents.WeaponCapacitor):getChargeShare()
    self:check(self.charge < 0.9, "the capacitor drains: %.2f", self.charge)
    self:go("close")
end

function steps.close(self)
    if self:elapsed() < DECIDE_S then return end
    local captain, guns = self:hunted()
    self:check(captain and guns, "from %.1f km it finds the player: captain %s, guns %s", CLOSE_M / 1000,
        tostring(captain), tostring(guns))
    self:go("away")
end

function steps.away(self)
    if self:elapsed() < CloakDefs.holdS + DECIDE_S then return end
    self:check(CloakSystem:of(self.playerShip.id) ~= nil, "the cloak still runs, for %.0f s more",
        CloakSystem:secondsLeft(self.playerShip))
    local captain, guns = self:hunted()
    self:check(not captain and not guns, "further off it loses the player again: captain %s, guns %s",
        tostring(captain), tostring(guns))
    local gun = Presence.DormantShips:batteryOf(self.playerShip).turrets[1]
    CombatEvents:shot(self.playerShip, WeaponSystem:resolveWeapon(gun.component), self.at)
    self:check(CloakSystem:of(self.playerShip.id) == nil, "the player's own shot ends the cloak")
    self:pressCloak()
    self:go("shown")
end

function steps.shown(self)
    if self:elapsed() < DECIDE_S then return end
    local captain, guns = self:hunted()
    self:check(captain and guns, "and the fighter is after the player again: captain %s, guns %s", tostring(captain),
        tostring(guns))
    local told = tostring(self.told)
    self:check(CloakSystem:of(self.playerShip.id) == nil and told:find("in " .. CloakDefs.pauseS .. " s") ~= nil,
        "pressed again, the key starts no cloak and says: %s", told)
    self:finish()
end

-- Also while the game loads or stands still.
function CloakedFightTest:onInput(data)
    local now = Engine:getTime()
    self.startedAt = self.startedAt or now
    if not self.done and now - self.startedAt > LIMIT_S then
        self:check(false, "done within %d s, it is at step '%s'", LIMIT_S, tostring(self.step or "start"))
        return self:finish()
    end
    Game.onInput(self, data)
end

function CloakedFightTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse then return end
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    if self.fighter then self:hold(self.step == "close" and CLOSE_M or FAR_M) end
    steps[self.step or "start"](self)
end

return CloakedFightTest
