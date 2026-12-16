-- The law's books in a running game and through a save (`LawSystem`, `Shared/Law/LawLedger`,
-- doc/script/law.md): starts the Galaxy scenario with its history, puts the player's ship beside what
-- a faction the history knows has under its law (a ship of its own where its law covers its ships, else
-- one of its stations), and has the player's ship hit it past the stray-shot tolerance through the
-- damage feed. Checks that a stray hit or two writes nothing; that the attack (an assault, or a station
-- attack) is reported after the witnesses' delay, not before, with the law's fine and bounty in the
-- history's ledger (`model.player.ledger`), the player's standing lowered and an `Offence` world event;
-- that destroying the ship then writes a murder bounty, making the player wanted; that no row with a key
-- of the live system only is in the history's ledger; and that the history's section saves and loads the
-- rows as they were. Logs each failed check and ends with a failure exit code.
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

---A faction the history knows, sworn to no one and not marauders, whose law is enforced: one whose law
---covers its ships first. Its history id, its entry, and whether its law covers its ships.
local function pickRealm()
    local fallback
    for id, entry in pairs(LiveHistory.liveOf) do
        if entry.entity and not FactionManager:isMarauders(entry.entity) and not FactionManager:liegeOf(entry.entity) then
            local enforces = LawSystem:lawOfRealm(id).enforces
            if enforces == "realm" then return id, entry, true end
            if enforces == "stations" and #(entry.stations or {}) > 0 then fallback = fallback or { id, entry } end
        end
    end
    if fallback then return fallback[1], fallback[2], false end
    return nil
end

---A live station of a faction's entry.
local function stationOf(entry)
    for _, station in ipairs(entry.stations or {}) do
        local e = station.entity or station
        if Registry:hasEntity(e) then return e end
    end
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
        local realm, entry, ships = pickRealm()
        self.realm, self.ships = realm, ships
        if not self:check(realm ~= nil, "a faction the history knows, whose law is enforced (%s)", tostring(realm)) then
            return self:finish()
        end
        -- Where its law covers its ships, a hauler of its own to hit; else one of its stations.
        local home = stationOf(entry)
        local near = home and EntityPosition.Get(home) or EntityPosition.Get(self.playerShip)
        if ships then
            self.victim = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = entry.leader, economy = false,
                position = Position(near.x + ScaleConfig:toGameUnits(20000, "starSystem"), near.y, near.z) })
        else
            self.victim = home
        end
        self.firstCrime = ships and "assault" or "stationAttack"
        if not self:check(self.victim ~= nil, "a %s of it to hit", ships and "ship" or "station") then return self:finish() end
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
        local crime = self.law.crimes[self.firstCrime]
        self:check(row ~= nil and row.fine == crime.fine and row.bounty == crime.bounty,
            "the %s is written in the history's ledger after %d s (fine %s, bounty %s)", self.firstCrime,
            self.law.reportDelayS, row and row.fine or "none", row and math.floor(row.bounty) or "none")
        local standing = model().player.standing[self.realm] or 0
        self:check(standing < self.standing0, "the player's standing with the realm fell (%.3f -> %.3f)", self.standing0, standing)
        self:check(#self.offences == 1 and self.offences[1].crime == self.firstCrime and self.offences[1].owner == "player",
            "an Offence world event told of it (%d)", #self.offences)
        if not self.ships then
            -- A station's law: no murder to write; the books go through the save as they are.
            self:check(LawLedger.status(row, self.law) == (row.bounty >= self.law.wantedBounty and "wanted" or "fined"),
                "the player's status there follows the books (%s)", LawLedger.status(row, self.law))
            self:saveAndLoad(row)
            return self:finish()
        end
        -- The ship is destroyed: the player's hits made the player its killer.
        self:hit(1)
        self.victim:get(CoreComponents.Health):setCurrentHealth(0)
        self:go("murder")
    elseif step == "murder" then
        local row = LawSystem:rowOf("player", self.realm)
        if not (row and row.bounty > 0) and self:elapsed() < self.law.reportDelayS + 10 then return end
        self:check(row and row.bounty == self.law.crimes.assault.bounty + self.law.crimes.murder.bounty,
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
