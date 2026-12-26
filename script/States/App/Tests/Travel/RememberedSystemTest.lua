-- A system the player left, as they last saw it, and the course back to a station in it
-- (doc/script/map.md, "A system you left"; doc/script/presence.md, "Wrecks left behind"). Starts the
-- Galaxy scenario knowing only home and leaves wrecks near the ship there, more than are kept, one with
-- a log and cargo. Two jumps on it
--   - opens home on the map: its bodies, a station, the gates and the wreck are where they were, none of
--     them a live entity, and a wreck the player never had in contact is not shown; a pan at the start of the
--     map's flight there leaves the map in the player's own system;
--   - reads the atlas as a save from before this has it, without the new field: home does not open;
--   - saves and loads, and finds both as they were (the size of each in the save is logged);
--   - sets a course to the station from the map: the autopilot flies through both gates and, at home, on
--     to that station.
-- There the wreck lies where it was, with its log and cargo, and is no longer kept as left. A course whose
-- station is gone says so and leaves the autopilot off. The wreck had broken up: beside it, its debris field
-- is made again. Its log gave a lead before the player left: one they dropped is not offered again, one
-- their leaving ended is.
--
-- The ship is put on each gate's axis before it flies, so the test does not wait on the crossing of a
-- whole system.
--
--   LTHEORY_REMEMBERED_SHOTS   a folder: a screenshot of home on the map, seen from two jumps away
--
--   LTHEORY_MUTE=1 ./target/release/ltr Travel/RememberedSystemTest
local SaveFile = require('SaveFile')
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local SaveGame = require('Core.Save.SaveGame')
local GameSave = require('States.GameSave')
local Items = require('Shared.Registries.Items')
local ShipKinds = require('Shared.Definitions.ShipKindDefs')
local Query = require('Shared.Query.Query')
local QueryKinds = require('Shared.Query.QueryKinds')
local Level = require('Shared.Definitions.DiscoveryDefs').Level
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local ConstructComponents = require('Modules.Constructs.Components')
local Discovery = require('Modules.Discovery')
local Factions = require('Modules.Factions.Components')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local Missions = require('Modules.Missions')
local WorldEvents = require('Shared.Helpers.WorldEvents')
local Salvage = require('Modules.Salvage')
local Travel = require('Modules.Travel')
local GalaxyRoute = require('Modules.Travel.Managers.GalaxyRoute')
local Game = require('States.App.LTheoryRedux')

---@class RememberedSystemTest: LimitTheoryRedux
local RememberedSystemTest = Subclass("RememberedSystemTest", Game)

local Knowledge, Atlas, Memory, LeftWrecks = Discovery.Knowledge, Discovery.Atlas, Discovery.Memory, Salvage.LeftWrecks
-- Frames to settle in a system before going on.
local SETTLE_FRAMES = 90
-- Seconds the autopilot has for each gate, and discovery to see the wrecks near the ship.
local GATE_S, SEEN_S = 120, 20
-- And the wreck's debris field to be made again, once the ship is beside it.
local FIELD_S = 60
-- And a station at home to bid for something the wreck can carry: what its log's lead asks for.
local BUYER_S = 60
local SLOT = "test-remembered"
local SHOTS = os.getenv('LTHEORY_REMEMBERED_SHOTS')
local WRECK, FAR_WRECK = "Lost Wren", "Unseen Heron"
local CARGO_UNITS = 37
-- Wrecks kept of a system in this test, and the emptier ones left beside the two above.
local KEPT, SMALL_WRECKS = 4, 6

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'RememberedSystemTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 0.3
scenario.historyYears = 100
scenario.knowledge = "home"
RememberedSystemTest.autostartScenario = scenario
RememberedSystemTest.autostartSeed = 7

function RememberedSystemTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function RememberedSystemTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("RememberedSystemTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("RememberedSystemTest: FAILED: " .. what, ...)
    end
    return ok
end

function RememberedSystemTest:finish()
    os.remove(GameSave.path(SLOT))
    Log.Info("RememberedSystemTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function RememberedSystemTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("RememberedSystemTest: saved %s", path)
end

function RememberedSystemTest:enter(phase)
    self.phase, self.phaseAt, self.frames = phase, Engine:getTime(), 0
end

local function near(p, x, y, z, by)
    return p ~= nil and math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2 + (p.z - z) ^ 2) <= by
end

---Two systems in a row away from home through open gates: the first linked to home, the second not.
---@return integer|nil first, integer|nil second
function RememberedSystemTest:pickWay()
    local systems, home = self.galaxy.systems, self.galaxySystem
    local direct = {}
    for _, a in ipairs(systems[home].links) do direct[a] = true end
    for _, a in ipairs(systems[home].links) do
        if not Travel.EntrySystem:closedWhy(a) then
            for _, b in ipairs(systems[a].links) do
                if b ~= home and not direct[b] then return a, b end
            end
        end
    end
    return nil
end

---A station of the live system with a key of its own, surveyed for the player.
---@return table|nil station Its entity, key, name and place
local function surveyStation()
    for _, thing in ipairs(Discovery.Things.list()) do
        local key = thing.what == "station" and Atlas:keyOf("entity", thing.key)
        if key then
            Knowledge:learn("entity", thing.key, Level.Surveyed, "survey", "station", { entity = thing.entity })
            local p = QueryKinds.positionOf(thing.entity)
            return { entity = thing.entity, key = key, name = Discovery.Things.ownName(thing.entity),
                x = p.x, y = p.y, z = p.z }
        end
    end
    return nil
end

---Leaves a wreck `off` game units from the ship.
---@param name string
---@param off number
---@param cargo table<integer, integer>
---@param record table|nil
local function leaveWreck(ship, name, off, cargo, record)
    local p = QueryKinds.positionOf(ship)
    return Salvage.WreckSystem:wreck({ kind = "Hauler", seed = 4711, name = name, found = true,
        position = Position(p.x + off, p.y + off * 0.25, p.z), cargo = cargo, scrap = record and 60 or 1,
        record = record })
end

---The leads from the lost ship's log, the newest last.
---@return MissionComponent[]
local function leads()
    local out = {}
    for _, mission in ipairs(Missions.Manager:all()) do
        local data = mission:get(Missions.Components.Mission)
        if data.kind == "WreckLead" and data.keyName and data.keyName:find(WRECK, 1, true) then out[#out + 1] = data end
    end
    return out
end

---Whether a station here that the player may dock at buys an item.
---@param item integer
---@return boolean
function RememberedSystemTest:isBought(item)
    return #Query.select({ kind = "station", where = { { "buys", item = item, atLeast = 1 },
        { "hostileToPlayer", is = false } } }, Query.context({ player = self.playerShip })) > 0
end

---The first raw material a station here buys, or nil.
---@return integer|nil
function RememberedSystemTest:boughtItem()
    local ids = {}
    for _, def in pairs(Items.RawMaterials) do ids[#ids + 1] = def.id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        if self:isBought(id) then return id end
    end
    return nil
end

---The player looks at a wreck.
function RememberedSystemTest:examine(wreck)
    WorldEvents:report("Examined", { by = self.playerShip, entity = wreck })
end

---What lies in the home system when the player leaves it.
function RememberedSystemTest:prepareHome()
    self.home = self.galaxySystem
    self.first, self.second = self:pickWay()
    if not self:check(self.second ~= nil, "a system two jumps from home %d is in reach", self.home) then
        return self:finish()
    end
    self.station = surveyStation()
    if not self:check(self.station ~= nil, "home has a station with a key") then return self:finish() end
    LeftWrecks.perSystem = KEPT
    local faction
    for entity in Registry:view(Factions.Faction) do faction = faction or entity end
    self.factionName = faction and faction:get(Factions.Faction):getName()
    local cargo = { [self.item] = CARGO_UNITS }
    self.lostAt = MarketplaceSystem:now()
    self.wreck = leaveWreck(self.playerShip, WRECK, 0.5, cargo, { name = WRECK, kind = "Hauler", faction = faction,
        cargo = { [self.item] = CARGO_UNITS }, killerName = "Red Kite", lostAt = self.lostAt })
    -- As one whose hull broke up.
    self.wreck:get(Salvage.Components.Wreck).brokeSeed = 99
    self:examine(self.wreck)
    if self:check(#leads() == 1, "its log gives a lead (%d)", #leads()) then
        for _, mission in ipairs(Missions.Manager:active()) do
            if mission:get(Missions.Components.Mission) == leads()[1] then Missions.System:drop(mission) end
        end
        self:check(leads()[1].status == "dropped", "which the player drops (%s)", tostring(leads()[1].status))
    end
    -- One full enough to be kept, but too far for the player ever to have had it in contact.
    leaveWreck(self.playerShip, FAR_WRECK, Discovery.System.reach * 3, { [self.item] = CARGO_UNITS - 1 })
    for i = 1, SMALL_WRECKS do leaveWreck(self.playerShip, "Scrap " .. i, 0.6 + 0.1 * i, {}) end
end

---Whether the wreck near the ship was noticed; its place then is where it must be again.
function RememberedSystemTest:wreckSeen()
    local data = Registry:hasEntity(self.wreck) and self.wreck:get(Salvage.Components.Wreck)
    if not data or not data:isSeen() then return false end
    return true
end

---The size in the save of what a section holds.
---@param id string
---@return integer|nil bytes
local function sectionBytes(id)
    for _, s in ipairs((SaveGame.collect())) do
        if s.id == id then return #SaveFile.encode(s.data) end
    end
    return nil
end

---What the game keeps of home from away, and home on the map.
---@param when string
function RememberedSystemTest:checkHomeOnMap(when)
    local seen = Memory:of(self.home)
    if not self:check(seen ~= nil, "%s, home is remembered", when) then return false end
    self:check(seen.at <= MarketplaceSystem:now(), "%s, it knows when it was last seen (%.0f)", when, seen.at)
    self:check(Memory:of(self.second) == nil, "%s, the system the player is in is not", when)
    local left = LeftWrecks:of(self.home)
    self:check(#left == KEPT, "%s, %d wrecks are kept there, the most allowed (%d)", when, #left, KEPT)

    local map = self:map()
    self:check(map.away == self.home and map:localSystem() == self.home, "%s, the map opens home", when)
    self:check(map:worldAlpha() == 0, "%s, with no rendered scene under it", when)
    self:check(map:lastSeenText() ~= nil, "%s, it says when it was seen (%s)", when, tostring(map:lastSeenText()))
    local counts, station, wreck, unseen, live = {}, nil, nil, nil, 0
    for _, e in ipairs(map.entries) do
        counts[e.kind] = (counts[e.kind] or 0) + 1
        if Registry:hasEntity(e.entity) then live = live + 1 end
        if e.key == self.station.key then station = e end
        if e.label == "Wreck of " .. WRECK then wreck = e end
        if e.label == "Wreck of " .. FAR_WRECK then unseen = e end
    end
    self:check(unseen == nil, "%s, the wreck the player never had in contact does not show", when)
    self:check(live == 0, "%s, nothing on it is a live entity (%d)", when, live)
    self:check(counts.star == 1 and (counts.planet or 0) > 0 and (counts.gate or 0) > 0,
        "%s, its star, %d planets and %d gates show", when, counts.planet or 0, counts.gate or 0)
    self:check((counts.ship or 0) == 0 and (counts.player or 0) == 0, "%s, and no ships", when)
    self:check(station and station.label == self.station.name and near(station.pos, self.station.x, self.station.y,
        self.station.z, 1), "%s, %s shows where it was", when, tostring(self.station.name))
    self:check(wreck ~= nil, "%s, the wreck of the %s shows", when, WRECK)
    if not station then return false end
    map:select({ entry = station })
    self:check(map:pilotTarget() == nil and map:pilotPoint() == nil, "%s, it is nothing to fly to here", when)
    self:check(map:pilotAction() == "engage" and map:courseTo() and #map:courseTo().path == 3,
        "%s, but a course of 2 jumps leads there", when)
    return true
end

---Opens the map and flies it to home; the first flight is broken off as it starts.
function RememberedSystemTest:flyMapHome()
    self:setMapMode(2)
    local map = self:map()
    map:flyTo({ system = self.home })
    map:panView(0, 0)
    map:trackSystem()
    self:check(map.away == nil, "a flight broken off as it starts leaves the map in the player's system")
    map:flyTo({ system = self.home })
end

---The atlas as a save from before the memory has it.
function RememberedSystemTest:checkOldSave()
    local saved = Atlas.systems[self.home].seen
    -- As the section writes and reads it, the records as they are.
    local same = function(r) return r end
    local data = Atlas:data(same)
    for _, d in ipairs(data) do d.seen = nil end
    local here, liveKeys = Atlas.here, Atlas.liveKeys
    Atlas:load(data, same)
    Atlas.here, Atlas.liveKeys = here, liveKeys
    self:check(Memory:of(self.home) == nil, "an old save remembers nothing of home")
    self:check(Atlas:systemOf(self.home).visits >= 1, "but knows it was visited")
    local map = self:map()
    map:flyTo({ system = self.here })
    map:flyTo({ system = self.home })
    self:check(map.away == nil, "and the map does not open it")
    Atlas.systems[self.home].seen = saved
end

---Back home: the wreck, and the autopilot on its way to the station.
function RememberedSystemTest:checkHome()
    self:check(self.galaxySystem == self.home, "the journey ends at home (%s)", tostring(self.galaxySystem))
    self:check(not GalaxyRoute:active(), "and is over")
    local ap = self.playerShip:get(ConstructComponents.AutoPilot)
    local target = ap and ap:isActive() and ap:getTargetEntity()
    self:check(target and Atlas:keyOf("entity", target.id) == self.station.key, "the autopilot flies on to %s (%s)",
        tostring(self.station.name), tostring(target))
    self:check(target ~= self.station.entity, "as it is now, not as the entity it was")
    local found, count = nil, 0
    for _, wreck in ipairs(Salvage.WreckSystem:getWrecks()) do
        if not wreck:get(require('Modules.Sites.Components').SitePiece) then count = count + 1 end
        if wreck:get(Salvage.Components.Wreck):getName() == "Wreck of " .. WRECK then found = wreck end
    end
    self:check(count >= KEPT, "the wrecks kept are back (%d)", count)
    self:check(#LeftWrecks:of(self.home) == 0, "and no longer kept as left")
    if not self:check(found ~= nil, "the wreck of the %s is one of them", WRECK) then return end
    self.wreck = found
    local at, data, log = self.wreckAt, found:get(Salvage.Components.Wreck), found:get(Salvage.Components.WreckLog)
    self:check(near(QueryKinds.positionOf(found), at.x, at.y, at.z, 1), "it lies where it lay")
    self:check(data:getCargo()[self.item] == CARGO_UNITS, "with its cargo (%s)", tostring(data:getCargo()[self.item]))
    self:check(data:isSeen(), "and the player still knows it")
    self:check(data.maxScrap == ShipKinds.Hauler.scrap and data:getShareLeft() <= 1,
        "with as much left of it as before (%.2f of %s scrap)", data:getShareLeft(), tostring(data.maxScrap))
    for _, other in ipairs(Salvage.WreckSystem:getWrecks()) do
        local bare = other:get(Salvage.Components.Wreck)
        if bare:getName() == "Wreck of Scrap " .. SMALL_WRECKS then
            local share = bare:getScrap() / ShipKinds.Hauler.scrap
            self:check(share > 0 and math.abs(bare:getShareLeft() - share) < 1e-6,
                "one without cargo has its share of scrap left (%.3f)", bare:getShareLeft())
        end
    end
    if self:check(log ~= nil, "with its log") then
        self:check(log.name == WRECK and log.killerName == "Red Kite" and math.abs(log.lostAt - self.lostAt) < 1,
            "which tells what it was, who hit it and when")
        local name = log.faction and Registry:hasEntity(log.faction) and log.faction:get(Factions.Faction):getName()
        self:check(name == self.factionName or not self:factionHere(), "and whom it flew for (%s)", tostring(name))
    end
end

---A course from another system to a battleship's wreck ends beside its hull, not in it.
function RememberedSystemTest:checkWreckCourse()
    local ship, name = self.playerShip, "Broken Anvil"
    local p = QueryKinds.positionOf(ship)
    local wreck = Salvage.WreckSystem:wreck({ kind = "Battleship", seed = 4712, name = name, found = true,
        position = Position(p.x + 30, p.y, p.z) })
    local at = QueryKinds.positionOf(wreck)
    local function arrive(label)
        AutoPilotSystem:disengage(ship)
        GalaxyRoute.path, GalaxyRoute.at = { self.first, self.home }, 1
        GalaxyRoute.course = { path = GalaxyRoute.path, system = self.home, what = "wreck", name = label,
            x = at.x, y = at.y, z = at.z }
        GalaxyRoute:arrived(self.home)
        return ship:get(ConstructComponents.AutoPilot):getPlace()
    end
    local place = arrive("Wreck of " .. name)
    if self:check(place ~= nil and place.key == "wreck:" .. tostring(wreck.id), "a course ends at the wreck") then
        local stop = require('Modules.Constructs.Managers.AutoPilotPlaces').stop(place, ship)
        -- Out of sight the hulk is not built and its size reads 0: the stop gap keeps the ship off the wreck.
        self:check(stop:distance(at) >= place.stopGap and stop:distance(at) > place.radius(),
            "the ship stops beside it (%.3f off its middle, hull %.3f)", stop:distance(at), place.radius())
    end
    self:check(arrive("Wreck of No Ship") == nil, "a course to a wreck that is gone ends here")
    AutoPilotSystem:disengage(ship)
end

---The lead of a wreck the player comes back to.
function RememberedSystemTest:checkLead()
    local before = leads()
    if #before ~= 1 then return end
    self:examine(self.wreck)
    self:check(#leads() == 1, "a lead the player dropped is not offered again (%d)", #leads())
    -- As a jump ends one that is running.
    before[1].status = "cold"
    self:examine(self.wreck)
    self:check(#leads() == 2, "one that ended because they left is (%d)", #leads())
    self:examine(self.wreck)
    self:check(#leads() == 2, "once (%d)", #leads())
end

---Whether the lost ship's faction is one of the live system's.
function RememberedSystemTest:factionHere()
    for _, faction in Registry:view(Factions.Faction) do
        if faction:getName() == self.factionName then return true end
    end
    return false
end

---A course whose station is gone when the player comes out in its system.
function RememberedSystemTest:checkGone()
    AutoPilotSystem:disengage(self.playerShip)
    local InGame = require('UI.HmGui.Views.Gameplay.InGame')
    local notice, told = InGame.notice, nil
    InGame.notice = function(view, text)
        told = text
        return notice(view, text)
    end
    -- As `begin` leaves it one jump before the end.
    GalaxyRoute.path, GalaxyRoute.at = { self.first, self.home }, 1
    GalaxyRoute.course = { path = GalaxyRoute.path, system = self.home, key = "station:Trade:0", what = "station",
        name = "Gone Station", x = 0, y = 0, z = 0 }
    GalaxyRoute:arrived(self.home)
    InGame.notice = notice
    self:check(told ~= nil and told:find("Gone Station is gone", 1, true) ~= nil, "a station that is gone is told (%s)",
        tostring(told))
    self:check(not GalaxyRoute:active() and not AutoPilotSystem:isActive(self.playerShip),
        "and the autopilot stays off")
end

---The live system's gate to system `toward`, or nil.
local function gateTo(toward)
    for entity in Registry:view(Travel.Components.Gate) do
        if entity:get(Travel.Components.Gate).toward == toward then return entity end
    end
    return nil
end

---Puts the ship on the axis of the gate to `toward`, 14 mouth radii in front of it, facing it.
function RememberedSystemTest:approach(toward)
    local gate = gateTo(toward)
    if not self:check(gate ~= nil, "a gate leads to system %d", toward) then return self:finish() end
    local _, _, _, f = Travel.GateManager:frameOf(gate)
    self:placeShip(self.playerShip, Travel.GateManager:pointOnAxis(gate, 14), Vec3f(-f.x, -f.y, -f.z))
end

---Jumps to system `to` without a gate; `next` is the phase once there.
function RememberedSystemTest:jump(to, next)
    local ok, why = self:switchSystem(to)
    if not self:check(ok, "the jump to system %d starts (%s)", to, tostring(why)) then return self:finish() end
    self.next = next
    self:enter("jumping")
end

function RememberedSystemTest:onInput(data)
    Game.onInput(self, data)
    if self.phase == "saving" then
        if self.saveJob then return end
        self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
        return self:enter("loading")
    end
    if self.phase == "loading" then
        if self.loadJob then return end
        return self:enter("loaded")
    end
    if not self.playerShip or self.historyTimelapse then return end
    -- A jump is held on to from its start: the game lets go of it once it is over.
    local job = self.loadJob
    if job and job.kind == "jump" and not self.jumpJob then self.jumpJob = job end
    if self.jumpJob then
        job = self.jumpJob
        if not job.done then return end
        self.jumpJob = nil
        self:check(job.ok == true, "the jump to system %d ended well (%s)", job.to, tostring(job.error))
        if job.ok ~= true then return self:finish() end
        self:enter(self.phase == "jumping" and self.next or self.phase == "firstGate" and "between" or "home")
    end
    if job and not job.done then return end
    self.frames = (self.frames or 0) + 1
    local now = Engine:getTime()

    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self.settledAt = self.settledAt or now
        self.item = self:boughtItem()
        if not self.item then
            if now - self.settledAt < BUYER_S then return end
            self:check(false, "a station at home buys a raw material within %d s", BUYER_S)
            return self:finish()
        end
        self:prepareHome()
        if self.wreck then self:enter("seeing") end
    elseif self.phase == "seeing" then
        if self:wreckSeen() then
            local p = QueryKinds.positionOf(self.wreck)
            self.wreckAt = { x = p.x, y = p.y, z = p.z }
            self:jump(self.first, "onward")
        elseif now - self.phaseAt > SEEN_S then
            self:check(false, "the wreck near the ship is noticed within %d s", SEEN_S)
            self:finish()
        end
    elseif self.phase == "onward" then
        if self.frames == SETTLE_FRAMES then self:jump(self.second, "away") end
    elseif self.phase == "away" then
        if self.frames < SETTLE_FRAMES then return end
        self.here = self.galaxySystem
        if self.frames == SETTLE_FRAMES then return self:flyMapHome() end
        if self:map().camera:flying() then return end
        if not self:checkHomeOnMap("away") then return self:finish() end
        self:checkOldSave()
        self:setMapMode(0)
        Log.Info("RememberedSystemTest: saved: discovery %d bytes (home as last seen %d); %d left wrecks %d bytes",
            sectionBytes("discovery") or 0, #SaveFile.encode(Memory:of(self.home)), LeftWrecks:count(),
            sectionBytes("salvage.leftWrecks") or 0)
        self:check(self:saveGame(SLOT, { name = "RememberedSystemTest" }), "the game starts saving")
        self:enter("saving")
    elseif self.phase == "loaded" then
        if self.frames < SETTLE_FRAMES then return end
        if self.frames == SETTLE_FRAMES then return self:flyMapHome() end
        if self:map().camera:flying() then return end
        if not self.shownAt then
            if not self:checkHomeOnMap("after the load") then return self:finish() end
            self.shownAt = self.frames
        end
        if SHOTS and self.frames < self.shownAt + 60 then
            if self.frames == self.shownAt + 40 then self.shot = SHOTS .. "/remembered-home.png" end
            return
        end
        self:approach(self.first)
        self:map():runPilotAction()
        self:check(self:map():pilotAction() == "cancel", "the same button calls it off")
        self:setMapMode(0)
        self:check(GalaxyRoute:active() and GalaxyRoute:jumpsLeft() == 2, "the course of 2 jumps is under way")
        self:check(AutoPilotSystem:isActive(self.playerShip), "the autopilot flies to the first gate")
        self:enter("firstGate")
    elseif self.phase == "between" then
        if self.frames < SETTLE_FRAMES then return end
        self:check(GalaxyRoute:nextSystem() == self.home, "the course goes on to home")
        self:approach(self.home)
        GalaxyRoute:flyOn()
        self:enter("secondGate")
    elseif self.phase == "firstGate" or self.phase == "secondGate" then
        if now - self.phaseAt > GATE_S then
            self:check(false, "the autopilot flies through the gate within %d s (%s)", GATE_S, self.phase)
            self:finish()
        end
    elseif self.phase == "home" then
        self:checkHome()
        self:checkGone()
        if not Registry:hasEntity(self.wreck) then return self:finish() end
        local p = QueryKinds.positionOf(self.wreck)
        self:placeShip(self.playerShip, Position(p.x, p.y, p.z + 0.5), Vec3f(0, 0, -1))
        self:enter("field")
    elseif self.phase == "field" then
        local field = self.wreck:get(Salvage.Components.Wreck):getField()
        local built = field and Registry:hasEntity(field) and field:get(Salvage.Components.DebrisField):isBuilt()
        if built or now - self.phaseAt > FIELD_S then
            self:check(built, "beside the wreck its debris field is made again (%.1f s)", now - self.phaseAt)
            self:enter("lead")
        end
    elseif self.phase == "lead" then
        -- What the lead asks for is bought here again, once the stations have bid.
        local bought = self:isBought(self.item)
        if bought or now - self.phaseAt > BUYER_S then
            self:check(bought, "a station still buys what the wreck carries (%.1f s)", now - self.phaseAt)
            self:checkLead()
            self:checkWreckCourse()
            self:finish()
        end
    end
end

return RememberedSystemTest
