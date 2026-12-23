-- Bounties and hunters (#884 step L4, #764; `SecurityProjectSystem`'s owner-keyed bounties, `HunterSystem`,
-- doc/script/law.md): starts the Galaxy scenario with a history, near a station of a realm the history
-- knows, and checks that:
-- - a pirate captain (an independent raider) that destroys one of the realm's haulers is wanted there,
--   and gets a bounty on the ship it flies, funded by the realm; hit by the player and by the realm's
--   patrol, then destroyed, its bounty is split by their damage (the player's three quarters) and
--   claimed in the books; while it lives, a second ship's offence in its name raises what the bounty
--   holds and leaves its target;
-- - the player's kills of the realm's ships raise their bounty, the first kill and then the rest, past
--   `huntedBounty`: the realm hunts the player, and a bounty is on the player's own ship, topped up
--   with each kill and not offered to the player, but never past what stays with the realm's leader;
-- - its hunters come out of a gate as one wing of the realm's ships and designs, their weapons on the
--   player's ship, and close in;
-- - the player jumps through that gate: the wing's survivors follow and come out of the gate the
--   player came through;
-- - a save mid-hunt keeps the hunt as it was and finds its wing again, still on the player;
-- - paying the bounty off outside the realm calls the hunters off and they let the player go;
-- - a new hunt whose hunters' losses pass the bounty it began for is given up: the bounty is forgiven,
--   with the kill that ended it, which a wing mate saw;
-- - a wing lost to the last ship just before the player jumps musters its next wave.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/BountyHuntersTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local Factions = require('Modules.Factions.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local Reputation = require('Modules.Factions.Managers.Reputation')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local ProjectManager = require('Modules.Projects.Managers.ProjectManager')
local SecurityProjectSystem = require('Modules.Projects.Systems.SecurityProjectSystem')
local GateManager = require('Modules.Travel.Managers.GateManager')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local HullStyles = require('Shared.Definitions.HullStyleDefs')
local ShipKinds = require('Shared.Definitions.ShipKindDefs')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local HunterSystem = require('Modules.Factions.Systems.HunterSystem')
local LawLedger = require('Shared.Law.LawLedger')
local HunterWaveDefs = require('Shared.Definitions.HunterWaveDefs')
local PlayerFaction = require('Modules.Player.Managers.PlayerFaction')
local PlayerContracts = require('Modules.Player.Managers.PlayerContracts')
local GameSave = require('States.GameSave')
local Game = require('States.App.LTheoryRedux')

local BountyHuntersTest = Subclass("BountyHuntersTest", Game)

local STEP_S = 150
-- Seconds the wing has to close in on the player; how much nearer it must come.
local CLOSE_S, CLOSER = 20, 0.8
-- Seconds a bounty has to be topped up once its offender's grew.
local TOP_UP_S = 20
-- Seconds the hunters have to let the player go once the bounty is paid.
local RELEASE_S = 20
local SLOT = "test-bounty-hunters"

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
BountyHuntersTest.autostartScenario = scenario
BountyHuntersTest.autostartSeed = 7

---A realm short of credits keeps what it has: a grown bounty takes no more than stays in the account.
---@param row table The player's row in the realm's books
---@param held ProjectComponent
function BountyHuntersTest:checkPoorRealm(row, held)
    local leader, before = Registry:alive(held.ownerId), held.escrow
    local account = AccountManager:accountOf(leader)
    local taken = AccountManager:balanceOf(leader) - (before + 1000)
    AccountManager:withdraw(account, taken, "test")
    row.bounty = row.bounty + 1e6
    for _ = 1, 20 do SecurityProjectSystem:openWanted(MarketplaceSystem:now()) end
    row.bounty = row.bounty - 1e6
    local left = AccountManager:balanceOf(leader)
    self:check(held.escrow > before and left >= held.escrow, "a bounty never holds more than its realm keeps (%d, %d left)",
        held.escrow, left)
    AccountManager:deposit(account, taken, "test")
end

function BountyHuntersTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("BountyHuntersTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("BountyHuntersTest: FAILED: " .. what, ...)
    end
    return ok
end

function BountyHuntersTest:finish()
    self.done = true
    Log.Info("BountyHuntersTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function BountyHuntersTest:go(step)
    Log.Info("BountyHuntersTest: step %s", step)
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function BountyHuntersTest:elapsed() return MarketplaceSystem:now() - (self.stepStart or MarketplaceSystem:now()) end

---A live station of a faction's entry.
local function stationOf(entry)
    for _, station in ipairs(entry.stations or {}) do
        local e = station.entity or station
        if Registry:hasEntity(e) then return e end
    end
end

---A realm the history knows, sworn to no one and not marauders, with a station here; one whose law
---covers its whole realm first. Its history id, entry and station.
local function pickRealm()
    local best
    for id, entry in pairs(LiveHistory.liveOf) do
        local station = entry.entity and stationOf(entry)
        if station and not FactionManager:isMarauders(entry.entity) and not FactionManager:liegeOf(entry.entity) then
            local enforces = LawSystem:lawOfRealm(id).enforces
            if enforces == "realm" and (not best or id < best[1] or best[4] ~= "realm") then
                best = { id, entry, station, enforces }
            elseif enforces == "stations" and not best then
                best = { id, entry, station, enforces }
            end
        end
    end
    if best then return best[1], best[2], best[3] end
end

---A live station outside the realm, or nil.
local function outsideStation(realm)
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local e = station.entity or station
        if Registry:hasEntity(e) then
            local _, _, key = Reputation:realmOf(e)
            if key ~= realm then return e end
        end
    end
end

local function near(at, dx, dy)
    return Position(at.x + ScaleConfig:toGameUnits(dx, "starSystem"), at.y + ScaleConfig:toGameUnits(dy or 0, "starSystem"), at.z)
end

local function metres(a, b)
    local p, q = EntityPosition.Get(a), EntityPosition.Get(b)
    local dx, dy, dz = p.x - q.x, p.y - q.y, p.z - q.z
    return ScaleConfig:toRealMeters(math.sqrt(dx * dx + dy * dy + dz * dz), "starSystem")
end

---Destroys a ship as a hit from `attacker` would.
local function kill(ship, attacker)
    DamageEvents:report(ship.id, attacker, 5)
    ship:get(CoreComponents.Health):setCurrentHealth(0)
end

---The open owner-keyed bounty on an offender, or nil.
local function bountyOn(offender)
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        if data.kind == "Destroy" and data.target.offender == offender and data:isOpen() then return project, data end
    end
end

function BountyHuntersTest:huntKey() return "h" .. tostring(self.realm) end

function BountyHuntersTest:hunt() return (HunterSystem:huntOf(self:huntKey())) end

function BountyHuntersTest:wing()
    local ships = {}
    for _, id in ipairs(HunterSystem:wingOf(self:huntKey())) do ships[#ships + 1] = Registry:alive(id) end
    return ships
end

---The nearest hunter's distance to the player's ship, in metres.
function BountyHuntersTest:nearestHunter()
    local best
    for _, ship in ipairs(self:wing()) do
        local d = metres(ship, self.playerShip)
        if not best or d < best then best = d end
    end
    return best
end

function BountyHuntersTest:sturdy()
    local health = self.playerShip:get(CoreComponents.Health)
    health:setMaxHealth(1e8)
    health:setCurrentHealth(1e8)
end

function BountyHuntersTest:onInput(data)
    Game.onInput(self, data)
    if self.done then return end
    if self.step == "save" and not self.saveStarted then
        self.saveStarted = true
        self.savedHunt = {}
        for k, v in pairs(self:hunt() or {}) do self.savedHunt[k] = v end
        self.savedWing = #self:wing()
        self:check(self:saveGame(SLOT, { name = "BountyHuntersTest", quiet = true }), "the game starts saving mid-hunt")
    elseif self.step == "save" and self.saveStarted and not self.saveJob and not self.loadStarted then
        self.loadStarted = true
        self:check(self:loadGame(GameSave.path(SLOT)), "the save starts loading")
        self.load = self.loadJob
    elseif self.step == "save" and self.loadStarted and self.load and self.load.done and not self.loadJob then
        self:check(self.load.ok == true, "the save loaded (%s)", tostring(self.loadError))
        if not self.load.ok then return self:finish() end
        self:go("loaded")
    end
end

function BountyHuntersTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse or self.step == "save" then return end
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local step = self.step or "start"
    if step == "start" then
        if not LiveHistory.system or not LiveHistory:model() then return end
        local realm, entry, station = pickRealm()
        if not self:check(realm ~= nil, "a realm the history knows with a station here (%s)", tostring(realm)) then
            return self:finish()
        end
        self.realm, self.entry, self.station = realm, entry, station
        self.law = LawSystem:lawOfRealm(realm)
        -- What the player is told, kept as it is queued (the HUD takes the cards off the queue).
        self.told = {}
        local notify = PlayerFaction.notify
        PlayerFaction.notify = function(faction, kind, eyebrow, title, text)
            self.told[eyebrow] = (self.told[eyebrow] or 0) + 1
            return notify(faction, kind, eyebrow, title, text)
        end
        -- The hunt at test speed: short musters and jumps, no second wave.
        HunterSystem.tickS, HunterSystem.musterS, HunterSystem.jumpS, HunterSystem.followS = 1, 2, 4, 4
        HunterSystem.waveIntervalS = 1e6
        local at = EntityPosition.Get(station)
        self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(near(at, 2500, 500))
        self:sturdy()
        AccountManager:deposit(AccountManager:accountOf(PlayerManager:getPlayer()), 500000, "income")
        -- The realm can pay for every bounty here.
        AccountManager:deposit(AccountManager:accountOf(entry.leader), 500000, "income")
        -- The pirate, a hauler of the realm's it preys on, and a patrol of the realm's.
        self.pirate = SpawnerSystem:spawnAgent({ kind = "Fighter", economy = false, position = near(at, 2000, -500) })
        local prey = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = entry.leader, economy = false, position = near(at, 2000) })
        self.patrol = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = entry.leader, economy = false,
            position = near(at, 2000, 1000) })
        self.pirateKey = LawSystem:offenderOf(self.pirate)
        Log.Info("BountyHuntersTest: realm %d (%s law, enforces %s), station %s, pirate %s (%s)", realm,
            tostring(self.law.kind), self.law.enforces, tostring(station), tostring(self.pirate), tostring(self.pirateKey))
        kill(prey, self.pirate)
        self:go("pirate wanted")
    elseif step == "pirate wanted" then
        local project, bounty = bountyOn(self.pirateKey)
        if not (project and bounty.method == "Bounty") then return end
        local row = LawSystem:rowOf(self.pirateKey, self.realm)
        self:check(row ~= nil and LawLedger.status(row, self.law) == "wanted", "the pirate's kill makes it wanted (%s, %d)",
            row and LawLedger.status(row, self.law) or "no row", row and math.floor(row.bounty) or 0)
        self:check(bounty.target.entity == self.pirate.id and bounty.escrow > 0 and bounty.failIf == nil,
            "a bounty is on the ship it flies, funded by the realm, with no time limit (%d)", bounty.escrow)
        self.bountyProject, self.firstEscrow = project, bounty.escrow
        -- Another ship offends in the pirate's name.
        LawSystem:commit({ owner = self.pirateKey, lasting = false, realm = self.realm, realmId = self.entry.entity.id,
            crime = "murder", at = MarketplaceSystem:now(), system = self.galaxySystem, hull = "test", ship = self.patrol.id })
        self:go("pirate again")
    elseif step == "pirate again" then
        local bounty = ProjectManager:dataOf(self.bountyProject)
        if bounty.escrow <= self.firstEscrow and self:elapsed() < TOP_UP_S then return end
        local row = LawSystem:rowOf(self.pirateKey, self.realm)
        self:check(bounty.escrow > self.firstEscrow and bounty.escrow >= math.floor(row.bounty),
            "a second murder raises what the bounty holds (%d -> %d of %d)", self.firstEscrow, bounty.escrow,
            math.floor(row.bounty))
        self:check(bounty:isOpen() and bounty.target.entity == self.pirate.id and bounty.contract.entity == self.pirate.id,
            "and a second ship's offence leaves it on the first")
        self.escrow = bounty.escrow
        self.before = PlayerManager:credits()
        DamageEvents:report(self.pirate.id, self.playerShip, 30)
        DamageEvents:report(self.pirate.id, self.patrol, 10)
        self.pirate:get(CoreComponents.Health):setCurrentHealth(0)
        self:go("pirate paid")
    elseif step == "pirate paid" then
        local data = ProjectManager:dataOf(self.bountyProject)
        if data and data:isOpen() then return end
        local share = math.floor(self.escrow * 30 / 40)
        local gained = math.floor(PlayerManager:credits() - self.before + 0.5)
        self:check(data and data.status == "done" and gained == share,
            "the bounty is split by damage: the player's three quarters (%d of %d: %d)", gained, self.escrow, share)
        self:check(data and data.spent == self.escrow, "and the patrol the rest (spent %s)", data and data.spent or "none")
        local row = LawSystem:rowOf(self.pirateKey, self.realm)
        self:check(row == nil or row.bounty == 0, "the pirate's bounty is claimed in the books")
        -- The player's crimes: the realm's haulers by its station, one destroyed first.
        local at = EntityPosition.Get(self.station)
        local per = self.law.crimes.murder.bounty
        self.victims = {}
        for i = 1, math.ceil(self.law.huntedBounty / per) + 1 do
            self.victims[i] = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = self.entry.leader, economy = false,
                position = near(at, 1500 + 200 * i, -800) })
        end
        kill(self.victims[1], self.playerShip)
        self:go("first kill")
    elseif step == "first kill" then
        if self:elapsed() < self.law.reportDelayS + 1 then return end
        local project, bounty = bountyOn("player")
        if not (project and bounty.contract) and self:elapsed() < self.law.reportDelayS + TOP_UP_S then return end
        local row = LawSystem:rowOf("player", self.realm)
        self.firstBounty = row and row.bounty or 0
        self:check(self.firstBounty > 0, "the first kill brings a bounty (%d)", math.floor(self.firstBounty))
        self.firstEscrow = bounty and bounty.escrow or 0
        local offered = false
        for _, open in ipairs(PlayerContracts:open()) do offered = offered or open.project == project end
        self:check(project ~= nil and bounty.contract ~= nil and not offered,
            "it is on the job board (%d), and not offered to the player", self.firstEscrow)
        for i = 2, #self.victims do kill(self.victims[i], self.playerShip) end
        self:go("hunted")
    elseif step == "hunted" then
        local row = LawSystem:rowOf("player", self.realm)
        if not (row and LawLedger.status(row, self.law) == "hunted" and self:hunt() and bountyOn("player")) then return end
        local _, held = bountyOn("player")
        if (held.escrow < math.floor(row.bounty) or not held.contract or held.contract.payout ~= held.escrow)
            and self:elapsed() < self.law.reportDelayS + TOP_UP_S then return end
        self:check(held.escrow > self.firstEscrow and held.escrow >= math.floor(row.bounty)
            and held.contract ~= nil and held.contract.payout == held.escrow,
            "the bounty holds and offers what the player is worth now (%d -> %d of %d)", self.firstEscrow, held.escrow,
            math.floor(row.bounty))
        self:check(row.bounty > self.firstBounty and row.bounty >= self.law.huntedBounty,
            "the kills raise the bounty past %d (%d -> %d)", self.law.huntedBounty, math.floor(self.firstBounty),
            math.floor(row.bounty))
        local _, bounty = bountyOn("player")
        self:check(bounty ~= nil and bounty.target.entity == self.playerShip.id,
            "a bounty is on the player's own ship (%s)", bounty and bounty.escrow or "none")
        self:checkPoorRealm(row, held)
        self:go("travel")
    elseif step == "travel" then
        local hunt = self:hunt()
        if not hunt or hunt.state == "muster" then return end
        -- The player waits by the gate the wing comes through, so it has little way to come.
        local gate = hunt.from and self.gates[hunt.from]
        if not gate then
            local first
            for toward, g in pairs(self.gates) do
                if not first or toward < first then first, gate = toward, g end
            end
        end
        if not self:check(gate ~= nil, "the system has a gate for the hunters (%s)", tostring(hunt.from)) then
            return self:finish()
        end
        self.gate = gate
        for toward, g in pairs(self.gates) do if g == gate then self.toward = toward end end
        self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(GateManager:pointOnAxis(gate, 12))
        self:go("arrive")
    elseif step == "arrive" then
        local hunt = self:hunt()
        if not hunt or hunt.state ~= "here" then return end
        local wing = self:wing()
        local kinds = {}
        for _, ships in ipairs(HunterWaveDefs.forWave(hunt.wave).ships) do
            for _ = 1, ships.count do kinds[#kinds + 1] = ships.kind end
        end
        self:check(#wing == #kinds, "the hunters come as one wing (%d of %d)", #wing, #kinds)
        local own, designed, aimed = true, true, true
        local style = HullStyles.forFactionType(self.entry.entity:get(Factions.Faction):getType())
        for i, ship in ipairs(wing) do
            local faction = FactionManager:factionOf(ship)
            own = own and faction ~= nil and faction.id == self.entry.entity.id
            local agent
            for _, a in ipairs(SpawnerSystem:getAgents()) do if a.entity.id == ship.id then agent = a end end
            -- One of the realm's designs of its kind (`SpawnerSystem:designSeed`), in the realm's hull style
            -- (unless its styled hull fell back to the legacy one).
            local kind = ShipKinds[agent and agent.kind or kinds[i]]
            local want = HullStyles.generationOf(style, kind.style or kind.name)
            local seeds = SpawnerSystem.designs[self.entry.leader.id .. ":" .. kind.name] or {}
            local ofRealm = false
            for _, seed in ipairs(seeds) do ofRealm = ofRealm or (agent ~= nil and agent.seed == seed) end
            designed = designed and ofRealm
                and (agent.generation == nil or agent.generation.id == (want and want.id))
            aimed = aimed and ship:get(Factions.CombatAgent).forcedTarget == self.playerShip.id
        end
        self:check(own, "they are the realm's ships")
        self:check(designed, "in its designs")
        self:check(aimed, "their weapons on the player's ship")
        self:check((self.told.HUNTERS or 0) > 0, "the player is told")
        self.startDistance = self:nearestHunter()
        self:go("close in")
    elseif step == "close in" then
        local d = self:nearestHunter()
        if not d then
            self:check(false, "the wing lives")
            return self:finish()
        end
        if d > self.startDistance * CLOSER then
            if self:elapsed() > CLOSE_S then
                self:check(false, "the wing closes in within %d s (%.0f -> %.0f m)", CLOSE_S, self.startDistance, d)
                return self:finish()
            end
            return
        end
        self:check(true, "the wing closes in (%.0f -> %.0f m in %.0f s)", self.startDistance, d, self:elapsed())
        self.from, self.wingSize = self.galaxySystem, #self:wing()
        local ok, why = self:switchSystem(self.toward, true)
        if not self:check(ok, "the player jumps through the gate to %s (%s)", tostring(self.toward), tostring(why)) then
            return self:finish()
        end
        self:go("jumped")
    elseif step == "jumped" then
        if self.galaxySystem ~= self.toward then return end
        self:sturdy()
        local hunt = self:hunt()
        if not hunt then
            self:check(false, "the hunt goes on after the jump")
            return self:finish()
        end
        if hunt.state ~= "here" then return end
        local wing = self:wing()
        self:check(#wing == self.wingSize, "the wing follows the player into %d (%d of %d)", self.toward, #wing, self.wingSize)
        local back = self.gates[self.from]
        local d = back and #wing > 0 and metres(wing[1], back)
        self:check(d ~= nil and d < 10000, "out of the gate the player came through (%.0f m from it)", d or -1)
        self:go("save")
    elseif step == "loaded" then
        if not self.playerShip then return end
        local hunt = self:hunt()
        local saved = self.savedHunt
        self:check(hunt ~= nil and hunt.state == saved.state and hunt.wave == saved.wave and hunt.losses == saved.losses
            and hunt.at == saved.at, "the hunt is as it was saved (%s, wave %s)", hunt and hunt.state or "none",
            hunt and hunt.wave or "none")
        local wing, aimed = self:wing(), true
        for _, ship in ipairs(wing) do aimed = aimed and ship:get(Factions.CombatAgent).forcedTarget == self.playerShip.id end
        self:check(#wing == self.savedWing and aimed, "its wing is found again, on the player's ship (%d of %d)", #wing,
            self.savedWing)
        self:sturdy()
        local outside = outsideStation(self.realm)
        local paid, why = LawSystem:settle(self.realm, outside)
        self:check(paid ~= nil and paid > 0, "the bounty is paid off outside the realm (%s, %s)", tostring(paid), tostring(why))
        self.wingIds = {}
        for i, ship in ipairs(wing) do self.wingIds[i] = ship.id end
        self:go("called off")
    elseif step == "called off" then
        if self:hunt() then return end
        local loose = true
        for _, id in ipairs(self.wingIds) do
            local ship = Registry:alive(id)
            local agent = ship and ship:get(Factions.CombatAgent)
            loose = loose and (not agent or agent.forcedTarget == nil)
        end
        self:check(loose, "paying it off calls the hunters off")
        self:go("released")
    elseif step == "released" then
        for _, id in ipairs(self.wingIds) do
            local ship = Registry:alive(id)
            local agent = ship and ship:get(Factions.CombatAgent)
            if agent and agent.target == self.playerShip.id then
                if self:elapsed() > RELEASE_S then
                    self:check(false, "the hunters let the player go within %d s", RELEASE_S)
                    return self:finish()
                end
                return
            end
        end
        self:check(true, "the hunters let the player go (%.0f s)", self:elapsed())
        -- A new hunt, written straight into the books: murders here, past the hunt's bounty.
        local entry = LawSystem:realmEntry(self.realm)
        for _ = 1, math.ceil(self.law.huntedBounty / self.law.crimes.murder.bounty) + 1 do
            LawSystem:commit({ owner = "player", lasting = true, realm = self.realm, realmId = entry and entry.entity.id,
                crime = "murder", at = MarketplaceSystem:now(), system = self.galaxySystem, hull = "test" })
        end
        self:go("second hunt")
    elseif step == "second hunt" then
        local hunt = self:hunt()
        if not hunt then return end
        if not self.lowered then
            -- What a single lost hunter is worth is more than this hunt began for.
            self.lowered = true
            hunt.against = 1
            self.secondBounty = LawSystem:rowOf("player", self.realm).bounty
        end
        if hunt.state ~= "here" then return end
        local wing = self:wing()
        if #wing == 0 then return end
        -- The player's own kill, before the wing's other ship: a murder the realm sees.
        local witnessed = LawLedger.witnessed
        LawLedger.witnessed = function(watch, offence, witnesses, dueAt)
            if offence.owner == "player" and offence.crime == "murder" then self.seen = (self.seen or 0) + 1 end
            return witnessed(watch, offence, witnesses, dueAt)
        end
        -- Seen wherever it is: some realms' laws reach only as far as their own stations.
        self.law.enforces = "realm"
        kill(wing[1], self.playerShip)
        self:go("given up")
    elseif step == "given up" then
        if self:hunt() then return end
        if not self.givenUpAt then
            self.givenUpAt = MarketplaceSystem:now()
            local row = LawSystem:rowOf("player", self.realm)
            self:check(row == nil or row.bounty == 0,
                "losing hunters worth more than the bounty, the realm gives it up (%d -> %d)",
                math.floor(self.secondBounty or 0), row and math.floor(row.bounty) or 0)
            self:check((self.told["HUNT GIVEN UP"] or 0) > 0, "and the player is told")
            self:check((self.seen or 0) > 0, "the kill that ended it was seen (%d)", self.seen or 0)
        end
        if MarketplaceSystem:now() - self.givenUpAt < self.law.reportDelayS + 2 then return end
        local row = LawSystem:rowOf("player", self.realm)
        self:check(row == nil or row.bounty == 0, "and is forgiven with the rest (%d)", row and math.floor(row.bounty) or 0)
        -- A hunt whose wing here has no ship left when the player jumps.
        local books, key = HunterSystem:booksOf(self.realm), self:huntKey()
        local hunt = { realm = self.realm, owner = "player", wave = 1, against = 1e9, losses = 0, state = "here",
            at = self.galaxySystem }
        books[key] = hunt
        HunterSystem:leave(self.galaxySystem, self.from)
        self:check(hunt.state == "muster" and hunt.nextAt >= MarketplaceSystem:now() + HunterSystem.waveIntervalS - 1,
            "a wing lost just before the player jumps musters the next wave later (%s)", hunt.state)
        books[key] = nil
        return self:finish()
    end
end

return BountyHuntersTest
