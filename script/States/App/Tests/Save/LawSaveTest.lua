-- The law's books in a running game and through a save (`LawSystem`, `Shared/Law/LawLedger`,
-- doc/script/law.md): starts the Galaxy scenario with its history, puts the player's ship beside a
-- ship of a faction the history knows, and has the player's ship hit it past the stray-shot tolerance
-- through the damage feed. Checks that a stray hit or two writes nothing; that the assault is reported
-- after the witnesses' delay, not before, as a fine in the history's ledger (`model.player.ledger`) with
-- the player's standing lowered and an `Offence` world event; that destroying the ship then writes a
-- murder bounty, making the player wanted; that no row with a key of the live system only is in the
-- history's ledger; and that the history's section saves and loads the rows as they were. Logs each
-- failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Save/LawSaveTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local Economy = require('Modules.Economy.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local WorldEvents = require('Shared.Helpers.WorldEvents')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local SaveGame = require('Core.Save.SaveGame')
local SaveContext = require('Core.Save.SaveContext')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local LawLedger = require('Shared.Law.LawLedger')
local Genesis = require('Modules.History.Managers.Genesis')
local Game = require('States.App.LTheoryRedux')

---@class LawSaveTest: LimitTheoryRedux
local LawSaveTest = Subclass("LawSaveTest", Game)

-- Simulated seconds a step may take.
local STEP_S = 120

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
LawSaveTest.autostartScenario = scenario
LawSaveTest.autostartSeed = 7

function LawSaveTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("LawSaveTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("LawSaveTest: FAILED: " .. what, ...)
    end
    return ok
end

function LawSaveTest:finish()
    Log.Info("LawSaveTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function LawSaveTest:go(step)
    Log.Info("LawSaveTest: step %s", step)
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function LawSaveTest:elapsed() return MarketplaceSystem:now() - (self.stepStart or MarketplaceSystem:now()) end

local function model() return Genesis.last and Genesis.last.model end
local function ledger() local m = model() return m and m.player and m.player.ledger end

---A live ship of a faction the history knows, sworn to no one, whose law reaches its ships, and that
---isn't the player's enemy; its history id and its faction's entry.
local function pickVictim()
    for id, entry in pairs(LiveHistory.liveOf) do
        if not FactionManager:isMarauders(entry.entity) and not FactionManager:liegeOf(entry.entity)
            and LawSystem:lawOfRealm(id).enforces == "realm" then
            for _, ship in ipairs(SpawnerSystem:getAgents()) do
                local e = ship.entity
                local own = Registry:hasEntity(e) and e:get(Economy.Ownership)
                local health = own and e:get(CoreComponents.Health)
                if own and own:getOwner() == entry.leader.id and health and not health:isDestroyed() then
                    return e, id, entry
                end
            end
        end
    end
    return nil
end

function LawSaveTest:hit(times)
    for _ = 1, times do DamageEvents:report(self.victim.id, self.playerShip, 5) end
end

function LawSaveTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse then return end
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local step = self.step or "start"
    if step == "start" then
        if not LiveHistory.system or not model() then return end
        local entry
        self.victim, self.realm, entry = pickVictim()
        if not self:check(self.victim ~= nil, "a ship of a faction the history knows, whose law covers its ships (%s)",
                tostring(self.realm)) then
            return self:finish()
        end
        -- The player's ship beside it, so the hits come from near; a hauler of its faction beside it to
        -- see the murder (the victim can't report its own).
        local at = EntityPosition.Get(self.victim)
        self.witness = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = entry.leader, economy = false,
            position = Position(at.x, at.y + ScaleConfig:toGameUnits(800, "starSystem"), at.z) })
        self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(
            Position(at.x + ScaleConfig:toGameUnits(300, "starSystem"), at.y, at.z))
        self.offences = {}
        WorldEvents:subscribe("Offence", function(e) self.offences[#self.offences + 1] = e end)
        self.standing0 = (model().player and model().player.standing[self.realm]) or 0
        self.law = LawSystem:lawOfRealm(self.realm)
        Log.Info("LawSaveTest: victim %s of faction %d, its law %s (tolerance %d hits)", tostring(self.victim), self.realm,
            self.law.kind, self.law.toleranceHits)
        self:hit(self.law.toleranceHits)
        self:go("stray")
    elseif step == "stray" then
        if self:elapsed() < self.law.reportDelayS + 2 then return end
        self:check(LawSystem:rowOf("player", self.realm) == nil, "%d stray hits write nothing", self.law.toleranceHits)
        self:hit(self.law.toleranceHits + 1)
        self:go("reporting")
    elseif step == "reporting" then
        if self:elapsed() < self.law.reportDelayS - 1 then
            if LawSystem:rowOf("player", self.realm) then
                self:check(false, "the assault is not written before the witnesses' delay (%.1f s)", self:elapsed())
                return self:finish()
            end
            return
        end
        if self:elapsed() < self.law.reportDelayS + 1 then return end
        local book = ledger()
        local row = book and LawLedger.row(book, "player", self.realm)
        self:check(row ~= nil and row.fine == self.law.crimes.assault.fine,
            "the assault is written as a fine in the history's ledger after %d s (%s)", self.law.reportDelayS,
            row and row.fine or "none")
        local standing = model().player.standing[self.realm] or 0
        self:check(standing < self.standing0, "the player's standing with the realm fell (%.3f -> %.3f)", self.standing0, standing)
        self:check(#self.offences == 1 and self.offences[1].crime == "assault" and self.offences[1].owner == "player",
            "an Offence world event told of it (%d)", #self.offences)
        -- The ship is destroyed: the player's hits made the player its killer.
        self:hit(1)
        self.victim:get(CoreComponents.Health):setCurrentHealth(0)
        self:go("murder")
    elseif step == "murder" then
        local row = LawSystem:rowOf("player", self.realm)
        if not (row and row.bounty > 0) and self:elapsed() < self.law.reportDelayS + 10 then return end
        self:check(row and row.bounty == self.law.crimes.murder.bounty,
            "the murder is written as a bounty (%s)", row and math.floor(row.bounty) or "none")
        self:check(row and LawLedger.status(row, self.law) == "wanted", "the player is wanted there (%s)",
            row and LawLedger.status(row, self.law) or "-")
        local liveOnly = 0
        for key in pairs(ledger().rows) do if key:find("live:") then liveOnly = liveOnly + 1 end end
        self:check(liveOnly == 0, "no row with a live-only key is in the history's ledger (%d)", liveOnly)
        self:saveAndLoad(row)
        return self:finish()
    end
end

---Saves, reads the save back and loads the history's section from it: the ledger's rows are as they were.
---@param row LawRow
function LawSaveTest:saveAndLoad(row)
    SaveGame.loadSchemas()
    local path = string.format("%s/law-save-test.save", os.getenv("TMPDIR") or "/tmp")
    local before = { fine = row.fine, bounty = row.bounty, offences = row.offences, hull = row.knownHulls[1],
        seen = row.lastSeen.system, rows = 0 }
    for _ in pairs(ledger().rows) do before.rows = before.rows + 1 end
    local m = model()
    SaveGame.save(path)
    local save, err = SaveGame.read(path)
    os.remove(path)
    if not self:check(save ~= nil, "the save reads back (%s)", tostring(err)) then return end
    SaveGame.sections["history"].load(SaveGame.sectionData(save, "history"), SaveContext("load"))
    self:check(model() ~= m, "the history is the loaded one")
    local loaded = ledger() and LawLedger.row(ledger(), "player", self.realm)
    local rows = 0
    for _ in pairs(ledger() and ledger().rows or {}) do rows = rows + 1 end
    self:check(loaded ~= nil and loaded.fine == before.fine and math.abs(loaded.bounty - before.bounty) < 1e-6
        and loaded.offences == before.offences and loaded.knownHulls[1] == before.hull and loaded.lastSeen.system == before.seen,
        "the player's row loads as it was (fine %s, bounty %s, %s offences)", loaded and loaded.fine or "-",
        loaded and math.floor(loaded.bounty) or "-", loaded and loaded.offences or "-")
    self:check(rows == before.rows, "and every row with it (%d of %d)", rows, before.rows)
end

return LawSaveTest
