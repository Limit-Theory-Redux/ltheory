-- Intel the player sells or follows (doc/script/intel.md), in a generated world with an economy. A warship
-- of a faction and a hauler of it are lost near the player's ship. Reaching the warship's wreck tells
-- nothing, its log is locked in its black box, and a full scan says no more than that; the first cut into
-- it takes the box out. The hauler's log is read by a full scan, and gives its lead on reaching it. A fleet
-- of the faction's enemy next to the player is a sighting, and so is its battle with the faction's ships.
-- Docked at the faction's station, the broker decrypts the box for its fee and buys it: the price leaves
-- the station's account for the player's, once. The fleet's sighting loses half its price in its half-life.
-- The hauler's piece is kept and its lead followed; the pieces are the same through a save; sold in the
-- end, it takes the lead along. No sale or fee makes or loses credits: all accounts together hold as much
-- as before. What was sold does not come back by reaching its wreck again, nor an entry of the history's in
-- another wreck that tells the same one.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_INTEL_SHOTS   a folder: saves the broker's screen there, before and after the sale and empty

local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local SaveGame            = require('Core.Save.SaveGame')
local SaveContext         = require('Core.Save.SaveContext')
local Registry            = require('Core.ECS.Registry')
local Query               = require('Shared.Query.Query')
local QueryKinds          = require('Shared.Query.QueryKinds')
local IntelDefs           = require('Shared.Definitions.IntelDefs')
local WorldEvents         = require('Shared.Helpers.WorldEvents')
local Economy             = require('Modules.Economy.Components')
local Factions            = require('Modules.Factions.Components')
local FactionManager      = require('Modules.Factions.Managers.FactionManager')
local Reputation          = require('Modules.Factions.Managers.Reputation')
local ThreatSystem        = require('Modules.Factions.Systems.ThreatSystem')
local MarketplaceSystem   = require('Modules.Economy.Systems.MarketplaceSystem')
local AccountManager      = require('Modules.Economy.Managers.AccountManager')
local PhysicsComponents   = require('Modules.Physics.Components')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local WreckSystem         = require('Modules.Salvage.Systems.WreckSystem')
local WreckLogs           = require('Modules.Salvage.Managers.WreckLogs')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local PlayerSalvageSystem = require('Modules.Player.Systems.PlayerSalvageSystem')
local MissionSystem       = require('Modules.Missions').System
local MissionManager      = require('Modules.Missions').Manager
local Intel               = require('Modules.Intel')
local ScanReads           = require('Modules.Sensors.Managers.ScanReads')
local ShipActions         = require('Input.ActionBindings.ShipActions')
local DockedScreen        = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local SimPacing           = require('States.App.Tests.Support.SimPacing')

local Store, Broker = Intel.Store, Intel.Broker

---@class IntelTradeTest: LimitTheoryRedux
local IntelTradeTest = Subclass("IntelTradeTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
IntelTradeTest.autostartScenario = scenario
IntelTradeTest.autostartSeed = 7

local SHOTS = os.getenv('LTHEORY_INTEL_SHOTS')
local TIME_SCALE = 4
-- Frames before the losses: the spawner's ships become agents once physics has stepped.
local SETTLE_FRAMES = 30
-- Simulated seconds a phase may take.
local PHASE_S = 120
-- Real seconds the broker's screen is shown before it is saved: the cards over it have gone by then.
local SHOT_S = 20

function IntelTradeTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("IntelTradeTest: FAILED: " .. what, ...)
    end
    return ok
end

function IntelTradeTest:finish()
    self.phase = "done"
    Log.Info("IntelTradeTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

-- Helpers ------------------------------------------------------------------------------------------------

local function ship() return PlayerManager:getShip() end
local function nameOf(faction) return faction:get(Factions.Faction):getName() end

---What the action line says of the wreck in reach.
local function salvageLine()
    local action = PlayerSalvageSystem:action(ship())
    return action and action.text or ""
end

local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---A place `x` and `y` metres off another.
local function off(at, x, y)
    return Position(at.x + units(x), at.y + units(y), at.z)
end

---Puts the player's ship at rest at a place.
local function moveTo(at)
    local body = ship():get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---The first seed whose ship, lost as `record` says, leaves a black box, or none.
local function seedFor(box, record)
    local seed, loss = 1, WreckLogs.keyOf(record)
    while WreckLogs.leavesBox(seed, loss) ~= box do seed = seed + 1 end
    return seed
end

---The station to deal with, whose broker takes the player in, its faction, and another faction.
local function sides()
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local entity = station.entity
        local buyer = entity and entity:isValid() and Broker.at(entity)
        if buyer and not FactionManager:isMarauders(buyer) and not Reputation:refusal(entity) then
            for _, other in ipairs(SpawnerSystem:getFactions()) do
                if other.entity ~= buyer and not FactionManager:isMarauders(other.entity)
                    and other.entity ~= FactionManager:factionOf(ship()) then
                    return entity, buyer, other
                end
            end
        end
    end
    return nil
end

---What an ore field holds that some station not hostile to the player buys.
local function cargoItem()
    local ctx = Query.context({ player = ship() })
    for _, field in ipairs(SpawnerSystem.fields or {}) do
        if Query.select({ kind = "station", where = { { "buys", item = field.item, atLeast = 1 },
            { "hostileToPlayer", is = false } } }, ctx)[1] then return field.item end
    end
    return nil
end

---The credits in every account of the game.
local function allCredits()
    local total = 0
    for _, account in Registry:view(Economy.PlayerBankAccount) do total = total + account:getAccountBalance() end
    return total
end

local function piecesOf(what)
    local out = {}
    for _, piece in ipairs(Store.pieces) do
        if piece.what == what then out[#out + 1] = piece end
    end
    return out
end

-- Phases -------------------------------------------------------------------------------------------------

function IntelTradeTest:onInit()
    self.passed, self.failed, self.frames = 0, 0, 0
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
    self:go("settle")
end

function IntelTradeTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

function IntelTradeTest:go(phase)
    self.phase, self.since, self.phaseAt = phase, nil, Engine:getTime()
end

function IntelTradeTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    self.frames = self.frames + 1
    if self.phase == "done" or self.frames < SETTLE_FRAMES or not ship() then return end
    self.since = self.since or MarketplaceSystem:now()
    if MarketplaceSystem:now() - self.since > PHASE_S then
        self:check(false, "phase %s ends in time", self.phase)
        return self:finish()
    end
    local ok, err = xpcall(function() self["on_" .. self.phase](self) end, debug.traceback)
    if not ok then
        self:check(false, "phase %s ran: %s", tostring(self.phase), tostring(err))
        self:finish()
    end
end

---A wreck of a ship of the buyer's faction, lost to the other's.
function IntelTradeTest:lose(kind, name, box, at)
    local cargo = { [self.item] = 20 }
    local record = {
        name = name, kind = kind, owner = self.buyerLeader, faction = self.buyer, cargo = cargo, jobKind = "haul",
        jobItem = self.item, killerName = "Test Raider", killerFaction = self.enemy.entity,
        lostAt = MarketplaceSystem:now(),
    }
    return WreckSystem:wreck({ kind = kind, seed = seedFor(box, record), name = name, position = at,
        velocity = Vec3d(0, 0, 0), rotation = Quat.Identity(), cargo = cargo, record = record })
end

---Boxes go by the loss, not the design alone; a locked log stays locked when its faction can't be found,
---and a ship of the player's own faction locks none.
function IntelTradeTest:checkBoxes()
    local with = 0
    for i = 1, 40 do
        if WreckLogs.leavesBox(5, "log:Test Twin " .. i .. ":100") then with = with + 1 end
    end
    self:check(with > 0 and with < 40, "of 40 ships of one design some leave a box (%d)", with)
    local log = WreckLogs.of(self.warship)
    local faction = log.faction
    log.faction = nil
    self:check(WreckLogs.isLocked(self.warship), "a locked log stays locked with its faction gone")
    log.faction = FactionManager:factionOf(PlayerManager:getPlayer())
    if log.faction then
        self:check(not WreckLogs.isLocked(self.warship), "a log of the player's own faction is open")
    end
    log.faction = faction
end

---Once a station buys an ore: the losses, 8 km off.
function IntelTradeTest:on_settle()
    self.item = cargoItem()
    if not self.item then return end
    local station, buyer, enemy = sides()
    if not self:check(station ~= nil, "a broker takes the player in, and there is another faction") then
        return self:finish()
    end
    self.station, self.buyer, self.enemy = station, buyer, enemy
    for _, entry in ipairs(SpawnerSystem:getFactions()) do
        if entry.entity == buyer then self.buyerLeader = entry.leader end
    end
    FactionManager:setRelation(buyer, enemy.entity, -1)
    AccountManager:deposit(AccountManager:accountOf(PlayerManager:getPlayer()), 20000, "test")
    AccountManager:deposit(AccountManager:accountOf(station), 50000, "test")
    self.here = QueryKinds.positionOf(ship())
    self.warship = self:lose("Fighter", "Test Lancer", true, off(self.here, 8e3, 0))
    self.hauler = self:lose("Hauler", "Test Hauler", false, off(self.here, 8e3, 6e3))
    self:checkBoxes()
    moveTo(off(self.here, 8e3, -450))
    self:go("locked")
end

---By the warship: its log is locked; the first cut, the salvage key held, takes its black box out.
function IntelTradeTest:on_locked()
    if PlayerSalvageSystem.inReach ~= self.warship then return end
    if not self.cutting then
        self.cutting = true
        self:check(#piecesOf("loss") == 0 and MissionManager:find(WreckLogs.keyOf(WreckLogs.of(self.warship))) == nil,
            "a log locked in its black box tells nothing and leads nowhere")
        self:check(salvageLine():find("black box", 1, true) ~= nil, "the salvage line names the box (%s)",
            salvageLine())
        self:scanLogs()
        ShipActions.Salvage.isDown = function() return true end
    end
    self.box = Store:find(WreckLogs.keyOf(WreckLogs.of(self.warship)))
    if not self.box then return end
    ShipActions.Salvage.isDown = nil
    self:check(self.box.how == "box" and self.box.locked and self.box.faction == nameOf(self.buyer),
        "the first cut takes out the encrypted black box of %s", tostring(self.box.faction))
    self:check(not PlayerSalvageSystem.boxInReach, "and the wreck holds it no more")
    self:check(not Broker.canFollow(self.box), "encrypted, it cannot be followed")
    moveTo(off(self.here, 8e3, 6e3 - 450))
    self:go("log")
end

---A full scan of each wreck: the warship's locked log stays locked, the hauler's is the player's.
function IntelTradeTest:scanLogs()
    ScanReads.keep(self.warship, ScanReads.Full)
    for what, read in pairs({ read = ScanReads.read(self.warship, ScanReads.Full),
        known = ScanReads.known(self.warship) }) do
        local lines = table.concat(ScanReads.lines(read, MarketplaceSystem:now()), " | ")
        self:check(read.log == nil and lines:find("LOG: black box, encrypted$") ~= nil,
            "a scan's %s tells nothing of a locked log but that (%s)", what, lines)
    end
    WorldEvents:report("Scanned", { by = ship(), entity = self.warship, level = ScanReads.Full })
    WorldEvents:report("Scanned", { by = self.station, entity = self.hauler, level = ScanReads.Full })
    WorldEvents:report("Scanned", { by = ship(), entity = self.hauler, level = ScanReads.Who })
    self:check(#piecesOf("loss") == 0, "a locked log, another's scan and one from afar give no intel (%d)",
        #piecesOf("loss"))
    WorldEvents:report("Scanned", { by = ship(), entity = self.hauler, level = ScanReads.Full })
    local piece = piecesOf("loss")[1]
    self:check(piece ~= nil and piece.name == "Test Hauler" and piece.how == "log", "a full scan of an open log does")
end

---By the hauler: its log, scanned already, is no second piece, and gives its lead.
function IntelTradeTest:on_log()
    if PlayerSalvageSystem.inReach ~= self.hauler then return end
    self.log = Store:find(WreckLogs.keyOf(WreckLogs.of(self.hauler)))
    if not self:check(self.log ~= nil and self.log.how == "log" and not self.log.locked,
        "the hauler's log is held") then
        return self:finish()
    end
    self:check(#piecesOf("loss") == 2, "reaching the wreck after the scan gives no second piece (%d)",
        #piecesOf("loss"))
    self:check(Broker.leadOf(self.log) ~= nil, "and gives its lead")
    self:check(self.log.other == nameOf(self.enemy.entity) and self.log.job ~= nil, "the piece copies the log (%s, %s)",
        tostring(self.log.other), tostring(self.log.job))
    self.seenAt = QueryKinds.positionOf(ship())
    self:spawn(self.enemy.leader, IntelDefs.Sighting.fleetMin, 4e3)
    self:go("fleet")
end

---Warships of a leader's in a row, `y` metres off the player.
function IntelTradeTest:spawn(leader, count, y)
    for i = 1, count do
        SpawnerSystem:spawnAgent({ kind = "Fighter", owner = leader, economy = false,
            position = off(self.seenAt, 400 * i, y) })
    end
end

function IntelTradeTest:on_fleet()
    for _, piece in ipairs(piecesOf("fleet")) do
        if piece.name == nameOf(self.enemy.entity) then self.fleet = piece end
    end
    if not self.fleet then return end
    self:check(self.fleet.ships >= IntelDefs.Sighting.fleetMin and self.fleet.how == "sighting",
        "the enemy's fleet is sighted (%d)", self.fleet.ships)
    -- What the two did meanwhile may have changed how they stand.
    FactionManager:setRelation(self.buyer, self.enemy.entity, -1)
    self:spawn(self.buyerLeader, IntelDefs.Sighting.battleMin, 4.6e3)
    ThreatSystem:addDanger(off(self.seenAt, 800, 4.3e3), 2 * IntelDefs.Sighting.danger, self.buyer)
    -- The player's ship looks at once: the fight costs the smaller side ships within seconds.
    require('Modules.Intel.Systems.IntelSystem').untilLook = 0
    self:go("battle")
end

function IntelTradeTest:on_battle()
    -- The system's own ships fight battles too.
    local own = nameOf(self.buyer)
    for _, piece in ipairs(piecesOf("battle")) do
        if piece.faction == own or piece.other == own then self.battle = piece end
    end
    if not self.battle then return end
    self:check(#piecesOf("fleet") <= 2, "seen again, a fleet is the same piece (%d)", #piecesOf("fleet"))
    self:check(Broker.careOf(self.battle, self.buyer) == 0, "a side of a battle does not buy it")
    local body = self.station:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, r = body:getPos(), body:getBoundingRadius()
    moveTo(Position(p.x + r * 3, p.y + r * 0.5, p.z))
    self:go("dock")
end

function IntelTradeTest:on_dock()
    if PlayerDockingSystem:isDocked() then
        DockedScreen.show("Data & intel")
        return self:go("offers")
    end
    if PlayerDockingSystem.inReach == self.station and not self.asked then self.asked = PlayerDockingSystem:dock() end
end

---Saves the broker's screen, once it has been drawn; true when it is done.
function IntelTradeTest:shot(name)
    if not SHOTS then return true end
    if Engine:getTime() - self.phaseAt < SHOT_S then return false end
    if self.shotOf ~= self.phase then
        self.shotOf, self.pendingShot = self.phase, string.format("%s/%s.png", SHOTS, name)
    end
    return not self.pendingShot
end

---Decrypts and sells the box, and follows the hauler's piece.
function IntelTradeTest:on_offers()
    if not self:shot("broker_before") then return end
    local station = self.station
    for _, piece in ipairs(Store.pieces) do
        local offer = Broker.offerFor(piece, station)
        Log.Info("IntelTradeTest: %s | %s | %d cr, %s, fee %d", Intel.Text.title(piece), Intel.Text.detail(piece),
            offer.price, offer.why, piece.fee)
    end
    local total = allCredits()
    local credits, till = PlayerManager:credits(), AccountManager:balanceOf(station)
    self:check(Broker.decrypt(self.box, station) and not self.box.locked, "the broker decrypts the box")
    if Registry:hasEntity(self.warship) then
        local read = ScanReads.read(self.warship, ScanReads.Full)
        self:check(read.locked == nil and read.log ~= nil, "and a scan of its wreck reads the log then")
    end
    self:check(PlayerManager:credits() == credits - self.box.fee
        and AccountManager:balanceOf(station) == till + self.box.fee, "for its fee, paid to the station")
    self:check(Broker.canFollow(self.box), "open, it can be followed")

    credits, till = PlayerManager:credits(), AccountManager:balanceOf(station)
    local price = Broker.offerFor(self.box, station).price
    local paid = Broker.sell(self.box, station)
    self:check(price > 0 and paid == price, "it buys the box of its faction's own ship at its price (%d, %d)",
        paid, price)
    self:check(PlayerManager:credits() == credits + paid and AccountManager:balanceOf(station) == till - paid,
        "the station pays it to the player")
    self:check(Broker.sell(self.box, station) == 0 and AccountManager:balanceOf(station) == till - paid
        and not Broker.canFollow(self.box), "once, and its lead is the buyer's")
    self:check(math.abs(allCredits() - total) < 0.01, "the game holds the same credits as before (%.2f, %.2f)",
        allCredits(), total)
    self.lead = Broker.follow(self.log)
    self:check(self.lead ~= nil and MissionSystem:tracked() == self.lead and #MissionManager:all(true) > 0,
        "the kept piece's lead is the tracked mission")
    self:go("bought")
end

---What was sold does not come back; the fleet's sighting grows old; all of it through a save.
function IntelTradeTest:on_bought()
    if not self:shot("broker_after") then return end
    local station, held = self.station, #Store.pieces
    WorldEvents:report("Examined", { by = ship(), entity = self.warship })
    WorldEvents:report("Salvaged", { by = ship(), entity = self.warship, item = self.item, units = 1 })
    self:check(#Store.pieces == held and Broker.offerFor(self.box, station).price == 0, "found again, it is still sold")
    Store:remove(self.box)
    WorldEvents:report("Salvaged", { by = ship(), entity = self.warship, item = self.item, units = 1 })
    self.box = Store:find(self.box.key)
    self:check(self.box ~= nil and Broker.offerFor(self.box, station).price == 0, "forgotten and learned again, too")
    self:sellHistory()

    local fresh = Broker.offerFor(self.fleet, station).price
    self.fleet.at = self.fleet.at - IntelDefs.HalfLifeS.fleet
    local old = Broker.offerFor(self.fleet, station).price
    self:check(fresh > 0 and math.abs(old - fresh / 2) <= 1, "a sighting halves in its half-life (%d, %d)", fresh, old)

    self:saveAndLoad()
    self:go("sold")
end

---Two wrecks that tell the same entry of the history: one piece, sold once.
function IntelTradeTest:sellHistory()
    local held = #Store.pieces
    for i = 1, 2 do
        local wreck = self:lose("Fighter", "Test Relic " .. i, false, off(self.here, 8e3, 12e3 + 1e3 * i))
        WreckLogs.of(wreck).history = { legend = 1, key = 41,
            line = "We hold the gate until the last ship is through." }
        WorldEvents:report("Examined", { by = ship(), entity = wreck })
        local piece = Store:find(WreckLogs.keyOf(WreckLogs.of(wreck)))
        self:check(#Store.pieces == held + 1 and piece ~= nil and piece.story ~= nil and not piece.locked,
            "wreck %d of an entry of the history: one piece (%d more)", i, #Store.pieces - held)
        local paid = piece and Broker.sell(piece, self.station) or 0
        self:check((paid > 0) == (i == 1), "that sells once (wreck %d, %d)", i, paid)
    end
end

---Saves, reads the save back and loads the intel's section from it: the pieces are as they were.
function IntelTradeTest:saveAndLoad()
    SaveGame.loadSchemas()
    local path = string.format("%s/intel-trade-test.save", os.getenv("TMPDIR") or "/tmp")
    local before = {}
    for i, piece in ipairs(Store.pieces) do before[i] = piece end
    SaveGame.save(path)
    local save, err = SaveGame.read(path)
    os.remove(path)
    if not self:check(save ~= nil, "the save reads back (%s)", tostring(err)) then return end
    Store:clear()
    SaveGame.sections["player.intel"].load(SaveGame.sectionData(save, "player.intel"), SaveContext("load"))
    local same = #Store.pieces == #before
    for i, piece in ipairs(Store.pieces) do
        local old = before[i]
        same = same and old ~= nil and piece ~= old and piece.key == old.key and piece.locked == old.locked
            and piece.at == old.at and piece.worth == old.worth and Store:isSold(piece) == Store:isSold(old)
    end
    self:check(same, "the pieces load as they were (%d of %d)", #Store.pieces, #before)
    self.log = Store:find(self.log.key)
    self:check(self.log ~= nil and Broker.leadOf(self.log) == self.lead, "and still know their wreck and its lead")
end

---The hauler's piece sold after all: its lead ends.
function IntelTradeTest:on_sold()
    self:check(Broker.sell(self.log, self.station) > 0, "the followed piece can be sold after all")
    self:check(MissionManager:dataOf(self.lead).status == "closed", "and takes its lead along (%s)",
        tostring(MissionManager:dataOf(self.lead).status))
    self:checkStations()
    if not SHOTS then return self:finish() end
    Store:clear()
    self:go("empty")
end

---An enemy's station found in two systems under one name is two pieces, each sold to a faction once.
function IntelTradeTest:checkStations()
    local Atlas = require('Modules.Discovery.Managers.Atlas')
    local IntelSources = require('Modules.Intel.Managers.IntelSources')
    local station = self.enemy.stations[1]
    if not self:check(station ~= nil and Registry:hasEntity(station), "the enemy has a station") then return end
    -- A station that turns the player away is an enemy's to them.
    local refusal = Reputation.refusal
    Reputation.refusal = function() return "turned away" end
    local here, found = Atlas.here, {}
    local ok, err = pcall(function()
        for i = 1, 2 do
            Atlas.here = (here or 0) + i
            found[i] = IntelSources.fromStation(station, ship())
        end
    end)
    -- Put back before anything is raised: the phases that follow ask them too.
    Atlas.here, Reputation.refusal = here, refusal
    assert(ok, err)
    if not self:check(found[1] ~= nil and found[2] ~= nil, "one of a name in each of two systems is learned") then
        return
    end
    for i = 1, 2 do
        self:check(Broker.sell(found[i], self.station) > 0 and Broker.sell(found[i], self.station) == 0,
            "the one of system %d sells to the faction once", i)
    end
end

---The broker's screen for a player who knows nothing.
function IntelTradeTest:on_empty()
    if self:shot("broker_empty") then self:finish() end
end

---@param data EventData
function IntelTradeTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        self.pendingShot = nil
    end
end

return IntelTradeTest
