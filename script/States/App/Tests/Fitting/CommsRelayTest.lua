-- What a comms relay does, in a running game (`CommsReach`, doc/script/fitting.md): starts the Galaxy scenario with
-- a history and, out in space, near the player's ship:
-- - an unarmed ship under fire gets help from a patrol of its faction within its relay's reach, one out of the
--   scene too, and none from beyond it; with a broken relay, or none, only from within its hull's transmitter;
--   its relay works at full power for as long as it calls;
-- - what only a ship of the player's hears shows on the player's HUD, as a contact shared by it, while the two
--   reach each other: not before the player's ship has a relay, nor with that broken or mended by a half, but again
--   once a repair module has made it whole, nor once they are too far apart; and it goes when the thing leaves the
--   other ship's earshot;
-- - nor does it give away a ship that cloaks: it goes once the other ship has lost it, though it is as near as
--   before, and is back when the cloak stops;
-- - of a contact more than one ship hears, the most any of them makes of it now counts;
-- - the player's own sensor doesn't hear such a contact, and can't scan it.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Fitting/CommsRelayTest
local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local CloakSystem = require('Modules.Constructs.Systems.CloakSystem')
local PhysicsComponents = require('Modules.Physics.Components')
local CoreComponents = require('Modules.Core.Components')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local SelfDefence = require('Modules.Factions.Systems.SelfDefenceSystem')
local Fitting = require('Modules.Fitting')
local CommsReach = require('Modules.Fitting.CommsReach')
local ShipPower = require('Modules.Fitting.ShipPower')
local PlayerAim = require('Modules.Player.Managers.PlayerAim')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerScan = require('Modules.Player.Managers.PlayerScan')
local SensorComponents = require('Modules.Sensors.Components')
local FleetContacts = require('Modules.Sensors.FleetContacts')
local Spectrum = require('Modules.Sensors.Spectrum')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local HudFeeds = require('Modules.UI.HudFeeds')
local BareHull = require('Shared.Definitions.BareHullDefs')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local Game = require('States.App.LTheoryRedux')

---@class CommsRelayTest: LimitTheoryRedux
local CommsRelayTest = Subclass("CommsRelayTest", Game)

local ShipFit = Fitting.ShipFit
local STEP_S = 60
-- Seconds a ship gets to be a contact of the others; and what is shared, to show, or to go once it isn't heard: a
-- turn to listen, and a signature that can be a second old.
local SETTLE_S, SHARE_S, GONE_S = 3, 4, 3.5
-- How far the other ship is from the player's, and from what it hears: past the transmitter, within a small relay.
local SCOUT_M, HEARD_M = 20e3, 1200

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
CommsRelayTest.autostartScenario = scenario
CommsRelayTest.autostartSeed = 7

-- A ship under fire: its kind, its relay, how far the patrol is, and whether that one comes.
local CALLS = {
    { "Hauler", "whole", 25e3, true }, { "Hauler", "whole", 38e3, false },
    { "Hauler", "broken", 25e3, false }, { "Hauler", "broken", 8e3, true },
    { "Miner", "no", 25e3, false }, { "Miner", "no", 8e3, true },
    { "Freighter", "whole", 60e3, true },
}

function CommsRelayTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("CommsRelayTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("CommsRelayTest: FAILED: " .. what, ...)
    end
    return ok
end

function CommsRelayTest:finish()
    self.done = true
    Log.Info("CommsRelayTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function CommsRelayTest:go(step)
    Log.Info("CommsRelayTest: step %s", step)
    self.step, self.stepAt = step, self.clock
end

function CommsRelayTest:elapsed() return self.clock - self.stepAt end

---@param at Position
---@param dx number Metres
---@param dy number|nil
---@return Position
local function off(at, dx, dy)
    local metre = ScaleConfig:toGameUnits(1, "starSystem")
    return Position(at.x + dx * metre, at.y + (dy or 0) * metre, at.z)
end

---@param a Entity
---@param b Entity
---@return number metres
local function gap(a, b)
    return EntityPosition.Get(a):distance(EntityPosition.Get(b)) / ScaleConfig:toGameUnits(1, "starSystem")
end

local function move(ship, at)
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---A ship that lasts through the test, and does nothing by itself but what `task` says.
local function spawn(kind, owner, at, task)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = owner, economy = false, lead = false, position = at })
    local health = ship:get(CoreComponents.Health)
    health:setMaxHealth(1e7)
    health:setCurrentHealth(1e7)
    if task then ship:add(Factions.CombatAgent(task, { off(at, 300), off(at, -300) })) end
    return ship
end

---The ship's slot with a comms relay, and that relay.
local function relayOf(ship)
    local slots = ship:get(Fitting.Components.Slots)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == "comms-relay" then return slot.id, module end
    end
    return nil
end

---Fits a cloak that hides all a ship gives off in its free slot: how much a design hides is `CloakTest`'s matter.
---@return boolean fitted
local function fitCloak(ship)
    local module = Fitting.ShipModule.create(Fitting.FittingData.get().designs["cloak-sm"])
    module.stats.center, module.stats.band = Spectrum.DECADES / 2, 1
    for _, slot in ipairs(ship:get(Fitting.Components.Slots):getSlots()) do
        if slot.type == "free" and ShipFit.fit(ship, slot.id, module) then return true end
    end
    return false
end

---The work asked of a ship's relays, 0 to 1.
local function relayWork(ship) return ShipPower.of(ship):askedOf("comms-relay") end

---The HUD's contact of an entity: its tier by a ship of the player's, and by their own sensor.
---@return integer shared 0 for none
---@return integer own
---@return number|nil distance metres
local function shownOf(entity)
    for _, c in ipairs(HudFeeds.sensor and HudFeeds.sensor.objects or {}) do
        if c.object.entity and c.object.entity.id == entity.id then return c.shared or 0, c.reading.tier, c.distance end
    end
    return 0, 0, nil
end

local steps = {}

function steps.start(self)
    if not LiveHistory.system or not LiveHistory:model() then return end
    for _, entry in pairs(LiveHistory.liveOf) do
        if entry.entity and entry.leader and not FactionManager:isMarauders(entry.entity)
            and (not self.owner or entry.entity.id < self.faction) then
            self.owner, self.faction = entry.leader, entry.entity.id
        end
    end
    if not self:check(self.owner ~= nil, "a faction is here") then return self:finish() end
    -- Away from everyone else.
    self.at = off(EntityPosition.Get(self.playerShip), 0, 3e6)
    self.call = 0
    self:go("nextCall")
end

function steps.nextCall(self)
    self.call = self.call + 1
    local call = CALLS[self.call]
    if not call then return self:go("fleet") end
    local kind, relay, patrolM = call[1], call[2], call[3]
    self.at = off(self.at, 0, 1e6)
    move(self.playerShip, self.at)
    self.victim = spawn(kind, self.owner, off(self.at, 500))
    self.attacker = spawn("Fighter", nil, off(self.at, 500, 900))
    self.patrol = spawn("Fighter", self.owner, off(self.at, 500 + patrolM), Enums.CombatTask.Patrol)
    local slot = relayOf(self.victim)
    if not self:check(slot ~= nil, "a %s is built with a relay", kind) then return self:finish() end
    if relay == "broken" then ShipFit.setHealth(self.victim, slot, 0) end
    if relay == "no" then ShipFit.unfit(self.victim, slot) end
    self:go("calls")
end

function steps.calls(self)
    if self:elapsed() < SETTLE_S then return end
    local kind, relay, _, comes = unpack(CALLS[self.call])
    local _, law = LawSystem:realmOf(self.victim)
    local reach = CommsReach.of(self.victim)
    self:check((reach == BareHull.comms) == (relay ~= "whole"), "a %s with %s relay reaches %.0f km", kind, relay,
        reach / 1000)
    for _ = 1, law.toleranceHits + 1 do DamageEvents:report(self.victim.id, self.attacker, 5) end
    self:check(FactionManager:defends(self.patrol, self.attacker) == comes,
        "under fire, a %s with %s relay %s a patrol %.1f km away", kind, relay, comes and "calls" or "doesn't reach",
        gap(self.patrol, self.victim) / 1000)
    if relay == "whole" then self:check(relayWork(self.victim) == 1, "its relay works at full power") end
    move(self.attacker, off(self.at, 0, 5e8))
    self:go("callEnds")
end

function steps.callEnds(self)
    if #SelfDefence.list > 0 then return end
    self:check(relayWork(self.victim) == 0, "and idles again after the fight (%.0f s)", self:elapsed())
    self:go("nextCall")
end

function steps.fleet(self)
    self.at = off(self.at, 0, 1e6)
    move(self.playerShip, self.at)
    self.scout = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = PlayerManager:getPlayer(), awaitsOrders = true,
        position = off(self.at, SCOUT_M) })
    self.heard = spawn("Fighter", self.owner, off(self.at, SCOUT_M + HEARD_M))
    self:check(fitCloak(self.heard), "a fighter takes a cloak")
    self:go("transmitter")
end

---Whether the contact is shared, or gone, within its time; logged with where it is.
---@return boolean over
function CommsRelayTest:awaitShared(shared, seconds, what)
    local tier, own, distance = shownOf(self.heard)
    if (tier >= 1) ~= shared and self:elapsed() < seconds then return false end
    self:check((tier >= 1) == shared, "%s: a fighter %.1f km from the player's hauler %s (tier %d, %d by the player's "
        .. "own sensor; %.1f s)", what, gap(self.scout, self.heard) / 1000,
        shared and "shows" or "doesn't show", tier, own, self:elapsed())
    self:check(own == 0, "the player's own sensor doesn't hear it")
    if shared then
        local real = gap(self.playerShip, self.heard)
        self:check(math.abs(distance - real) < 0.01 * real, "it shows where it is, %.1f km away (%.1f)",
            distance / 1000, real / 1000)
    end
    return true
end

function steps.transmitter(self)
    if self:elapsed() < SHARE_S then return end
    self:check(#FleetContacts:getLinked() == 0, "%.1f km apart, two transmitters don't link the ships",
        gap(self.playerShip, self.scout) / 1000)
    self:awaitShared(false, 0, "without a relay")
    for _, slot in ipairs(self.playerShip:get(Fitting.Components.Slots):getSlots()) do
        if slot.type == "free" and not self.playerShip:get(Fitting.Components.Slots):getModule(slot.id) then
            self.slot = slot.id
        end
    end
    local design = Fitting.FittingData.get().designs["comms-sm"]
    local ok, why = ShipFit.fit(self.playerShip, self.slot, Fitting.ShipModule.create(design))
    self:check(ok, "a relay goes in the player's free slot (%s)", tostring(why))
    self:go("relay")
end

---Has another ship hear the contact as well, better and then worse than the scout does, and leave the fleet.
function CommsRelayTest:checkMost()
    local contact, other = FleetContacts.contacts[self.heard.id], self.playerShip
    local scouts = contact.tier
    FleetContacts:note(other, contact.object, scouts + 1)
    self:check(contact.tier == scouts + 1, "of two ships that hear it, the one that makes more of it counts")
    FleetContacts:note(other, contact.object, 1)
    self:check(contact.tier == scouts, "until it makes less of it than the other")
    FleetContacts:note(other, contact.object, scouts + 1)
    FleetContacts:prune()
    self:check(contact.tier == scouts and FleetContacts.contacts[self.heard.id] == contact,
        "or isn't linked any more, when only the other's counts")
end

function steps.relay(self)
    if not self:awaitShared(true, SHARE_S, "with a relay") then return end
    self:checkMost()
    self:check(relayWork(self.playerShip) == 1 and relayWork(self.scout) == 1, "both relays work at full power")
    PlayerAim:pick(self.heard)
    self:go("scan")
end

function steps.scan(self)
    if self:elapsed() < 1.5 then return end
    local target = self.playerShip:get(SensorComponents.Sensor):getTargetEntity()
    self:check(target ~= nil and target.id == self.heard.id and not PlayerScan:hasTarget(self.playerShip),
        "it can be targeted, and the player's scan reads nothing of it")
    PlayerAim:clearTarget()
    move(self.heard, off(self.at, SCOUT_M + 90e3))
    self:go("leaves")
end

function steps.leaves(self)
    if not self:awaitShared(false, GONE_S, "out of its earshot") then return end
    move(self.heard, off(EntityPosition.Get(self.scout), HEARD_M))
    self:go("returns")
end

function steps.returns(self)
    if not self:awaitShared(true, SHARE_S, "back again") then return end
    local why = CloakSystem:start(self.heard)
    self:check(why == nil, "the fighter cloaks (%s)", tostring(why))
    self:go("cloaked")
end

function steps.cloaked(self)
    if not self:awaitShared(false, GONE_S, "cloaked") then return end
    self:check(CloakSystem:of(self.heard.id) ~= nil and gap(self.scout, self.heard) < 1.2 * HEARD_M,
        "its cloak still runs, and it is as near the hauler as before (%.1f km)", gap(self.scout, self.heard) / 1000)
    CloakSystem:stop(self.heard)
    self:go("uncloaked")
end

function steps.uncloaked(self)
    if not self:awaitShared(true, SHARE_S, "with its cloak off") then return end
    ShipFit.setHealth(self.playerShip, self.slot, 0)
    self:go("broken")
end

function steps.broken(self)
    if not self:awaitShared(false, 2, "with the player's relay broken") then return end
    self:check(relayWork(self.playerShip) == 0 and relayWork(self.scout) == 0, "the relays idle")
    self:mendHalf()
    self:go("halfMended")
end

---Gives the player's relay half its health, as a repair module does in flight.
function CommsRelayTest:mendHalf()
    local _, module = relayOf(self.playerShip)
    self:check(ShipFit.mendModules(self.playerShip, module.health.max / 2) == 0, "the relay is mended by a half")
end

---Checks how far the player's relay reaches, as a share of what a whole one does.
function CommsRelayTest:checkReach(share)
    local _, module = relayOf(self.playerShip)
    local reach = CommsReach.of(self.playerShip)
    self:check(math.abs(reach - share * module.stats.range) < 1, "by its health, it reaches %.0f km", reach / 1000)
end

function steps.halfMended(self)
    if self:elapsed() < SHARE_S then return end
    self:checkReach(0.5)
    self:awaitShared(false, 0, "which is too short")
    self:mendHalf()
    self:go("mended")
end

function steps.mended(self)
    if not self:awaitShared(true, SHARE_S, "mended") then return end
    self:checkReach(1)
    move(self.scout, off(self.at, 35e3))
    move(self.heard, off(self.at, 35e3 + HEARD_M))
    self:go("apart")
end

function steps.apart(self)
    if not self:awaitShared(false, 2, "with the two ships 35 km apart") then return end
    self:finish()
end

function CommsRelayTest:onInput(data)
    Game.onInput(self, data)
    local loading = self.historyTimelapse or (self.loadJob and not self.loadJob.done) or not self.playerShip
    if self.done or loading then return end
    self.clock = (self.clock or 0) + data:deltaTime()
    if not self.step then self:go("start") end
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", self.step)
        return self:finish()
    end
    steps[self.step](self)
end

return CommsRelayTest
