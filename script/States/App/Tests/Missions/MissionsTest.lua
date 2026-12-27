-- Drives a mission through its steps in a generated world with an economy. A test source offers a
-- test lead when the player examines a wreck: its wreck is the one examined, its buyer the nearest
-- friendly station that buys what the wreck carried, and its step about a station that does not
-- exist is left out. The lead's first step (reach the wreck) is done at once and adds a step (use an
-- action); collecting the cargo is seen on the mission system's clock; the game is saved and loaded
-- with the lead half done (its roles, steps, the tracked mission and the offered wreck come back);
-- docking at the buyer and selling there complete it. The same wreck offers no second lead; notices
-- wait while the player is in a fight; a lead whose wreck is removed goes cold; a dropped one is
-- dropped. With more missions than the Missions panel has room for, it lists the tracked one first and
-- keeps to its room, and their waiting "new" notices are one. A bounty's Reach step ends on its target's
-- capture (complete by the player's fleet, cold by another ship) while a plain Reach step does not, and a
-- Destroy step is done by a capture by another of the player's ships. Only the test's source offers
-- missions. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MISSIONS_SEED   the universe seed (default 7)

local Registry            = require('Core.ECS.Registry')
local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')
local GameSave            = require('States.GameSave')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local Query               = require('Shared.Query.Query')
local QueryKinds          = require('Shared.Query.QueryKinds')
local WorldEvents         = require('Shared.Helpers.WorldEvents')
local DamageEvents        = require('Shared.Helpers.DamageEvents')
local MissionDefs         = require('Shared.Definitions.MissionDefs')
local Missions            = require('Modules.Missions')
local MarketplaceSystem   = require('Modules.Economy.Systems.MarketplaceSystem')
local InventoryManager    = require('Modules.Economy.Managers.InventoryManager')
local Economy             = require('Modules.Economy.Components')
local PhysicsComponents   = require('Modules.Physics.Components')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local WreckSystem         = require('Modules.Salvage.Systems.WreckSystem')
local Salvage             = require('Modules.Salvage.Components')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local PlayerTrade         = require('Modules.Player.Managers.PlayerTrade')
local SimPacing           = require('States.App.Tests.Support.SimPacing')

local MissionManager, MissionSystem, MissionSources, MissionSteps =
    Missions.Manager, Missions.System, Missions.Sources, Missions.Steps

---@class MissionsTest: LimitTheoryRedux
local MissionsTest = Subclass("MissionsTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
MissionsTest.autostartScenario = scenario
MissionsTest.autostartSeed = tonumber(os.getenv('LTHEORY_MISSIONS_SEED')) or 7

local TIME_SCALE = 4
-- Frames before the lead is offered: the spawner's ships become agents once physics has stepped.
local SETTLE_FRAMES = 30
-- Simulated seconds a phase may take.
local PHASE_S = 60
local SLOT = "test-missions"

function MissionsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("MissionsTest: FAILED: " .. what, ...)
    end
end

function MissionsTest:finish()
    self.phase = "done"
    Log.Info("MissionsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

-- The test's mission kinds and source -------------------------------------------------------------------

local function register()
    MissionDefs.register({
        id = "TestLead", source = "lead", title = "{wreck}",
        text = "Take what {wreck} carried to {buyer}",
        roles = {
            { name = "wreck", keep = true, select = { kind = "wreck", where = { { "cargoTop" } } } },
            { name = "buyer", rebind = true, select = { kind = "station",
                where = { { "buys", item = { role = "wreck", prop = "cargoTop" }, atLeast = 1 }, { "hostileToPlayer", is = false } },
                near = { role = "wreck" }, order = "nearest" } },
            { name = "ghost", optional = true, select = { kind = "station", where = { { "name", is = "No Such Station" } } } },
        },
        steps = {
            { kind = "Reach", role = "wreck", within = 5e3 },
            { kind = "Collect", role = "wreck", item = { role = "wreck", prop = "cargoTop" }, units = 2 },
            { kind = "Dock", role = "buyer", hidden = true },
            { kind = "Deliver", role = "buyer", item = { role = "wreck", prop = "cargoTop" }, units = 1, hidden = true },
            { kind = "Reach", role = "ghost" },
        },
        -- Reaching the wreck reads its log: an action to use comes next.
        stepDone = function(view, index)
            if view.data.steps[index].kind == "Reach" and index == 1 then
                return { { kind = "Use", action = "testLogRead", text = "Read the wreck's log" } }
            end
            return nil
        end,
    })
    MissionDefs.register({
        id = "TestWatch", source = "lead", title = "Watch {wreck}",
        roles = { { name = "wreck", keep = true, select = { kind = "wreck" } } },
        steps = { { kind = "Examine", role = "wreck" } },
    })
    MissionSources:register("TestWrecks", {
        events = { "Examined" },
        heard = function(sources, _, e)
            if e.by == PlayerManager:getShip() then
                sources:offer("TestWrecks", { kind = "TestLead", key = e.entity, given = { wreck = e.entity } })
            end
        end,
    })
end

-- Helpers ------------------------------------------------------------------------------------------------

local function playerPosition()
    return QueryKinds.positionOf(PlayerManager:getShip())
end

local function hold()
    return PlayerManager:getShip():get(Economy.Inventory)
end

---An item a friendly station buys: one of the ore fields' items, else the lowest item any of them bids
---for (the market's bids come and go as the economy runs).
local function itemSomeoneBuys()
    local ctx = Query.context({ player = PlayerManager:getShip() })
    for _, field in ipairs(SpawnerSystem.fields or {}) do
        local found = Query.select({ kind = "station",
            where = { { "buys", item = field.item, atLeast = 1 }, { "hostileToPlayer", is = false } } }, ctx)
        if found[1] then return field.item end
    end
    local lowest = nil
    for _, station in ipairs(Query.select({ kind = "station", where = { { "hostileToPlayer", is = false } } }, ctx)) do
        local market = station:get(Economy.Marketplace)
        for _, bid in ipairs(market and market:getBids() or {}) do
            local item = Registry:hasEntity(bid) and bid:get(Economy.Item):getItem()
            if item and (not lowest or item < lowest) then lowest = item end
        end
    end
    return lowest
end

---A wreck by the player. With `item`, 5 units of it are all it carries (the parts a wreck may keep are
---taken out), so it is what the lead reads off the wreck.
local function makeWreck(name, item)
    local at = playerPosition()
    local offset = ScaleConfig:toGameUnits(2e3, "starSystem")
    local wreck = WreckSystem:wreck({ kind = "Hauler", seed = 7, name = name,
        position = Position(at.x + offset, at.y, at.z), velocity = Vec3d(0, 0, 0), rotation = Quat.Identity(),
        cargo = item and { [item] = 5 } or {} })
    if item then
        local hold = wreck:get(Salvage.Wreck)
        local others = {}
        for other, units in pairs(hold.cargo) do
            if other ~= item then others[#others + 1] = { other, units } end
        end
        for _, entry in ipairs(others) do hold:take(entry[1], entry[2]) end
    end
    return wreck
end

local function missionsOf(kind)
    local out = {}
    for _, mission in ipairs(MissionManager:all()) do
        if MissionManager:dataOf(mission).kind == kind then out[#out + 1] = mission end
    end
    return out
end

local function currentKind(mission)
    local data = MissionManager:dataOf(mission)
    local step = data and data:currentStep()
    return step and step.kind
end

---Takes the queued notices, `kind:text` each.
local function drainNotices()
    local out = {}
    while true do
        local notice = MissionSystem:nextNotice()
        if not notice then return out end
        out[#out + 1] = notice.kind .. ":" .. notice.text
    end
end

-- Phases -------------------------------------------------------------------------------------------------

function MissionsTest:onInit()
    self.passed, self.failed, self.frames = 0, 0, 0
    -- Only the test's own missions: the tutorials would come with the wreck examined.
    GameState.ui.tutorials = false
    -- The test takes the notices off the queue itself: the HUD's cards leave them.
    local cards = require('Modules.UI.Systems.MissionRenderSystem')
    self.drawCards, cards.drawCards = cards.drawCards, function() end
    register()
    -- Only the test's own source: the game's (discoveries, wrecks, contracts) would offer missions of
    -- their own with the system found and the wreck examined, ahead of the test's lead.
    for name in pairs(MissionSources.sources) do
        if name ~= "TestWrecks" then MissionSources.sources[name] = nil end
    end
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
    self.phase = "settle"
end

function MissionsTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

function MissionsTest:go(phase)
    self.phase, self.since = phase, MarketplaceSystem:now()
end

function MissionsTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    self.frames = self.frames + 1
    local ok, err = xpcall(function() self:step() end, debug.traceback)
    if not ok then
        self:check(false, "phase %s ran: %s", tostring(self.phase), tostring(err))
        self:finish()
    end
end

function MissionsTest:step()
    local phase = self.phase
    if phase == "settle" then
        -- Stations post their first bids at random moments, and the lead needs one.
        local ready = self.frames >= SETTLE_FRAMES and itemSomeoneBuys() ~= nil
        if ready or MarketplaceSystem:now() > PHASE_S then self:offerLead() end
        return
    elseif phase == "done" or phase == "loading" and self.loadJob then
        return
    end
    if self.since and MarketplaceSystem:now() - self.since > PHASE_S then
        self:check(false, "phase %s ends in time (%s)", phase, self:where())
        return self:finish()
    end
    if phase == "collect" then
        if currentKind(self.lead) == "Dock" then self:saveMidway() end
    elseif phase == "loading" then
        self:checkLoaded()
    elseif phase == "reach" then
        if PlayerDockingSystem.inReach == self.buyer then
            self:check(PlayerDockingSystem:dock(), "the player asks to dock at the buyer")
            self:go("docking")
        end
    elseif phase == "docking" then
        if PlayerDockingSystem:isDocked() then self:deliver() end
    elseif phase == "cold" then
        if not MissionManager:dataOf(self.watch):isActive() then self:checkCold() end
    end
end

---Where the player's ship is and what its docking is doing, for a phase that runs out of time.
---@return string
function MissionsTest:where()
    local ship = PlayerManager:getShip()
    if not ship then return "no ship" end
    local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
    local rb = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, v = rb:getPos(), rb:getVelocity()
    local metre = ScaleConfig:toGameUnits(1, "starSystem")
    local text = string.format("docking phase %s, speed %.1f m/s", tostring(DockingSystem:phaseOf(ship)),
        math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) / metre)
    if self.buyer and Registry:hasEntity(self.buyer) then
        local b = self.buyer:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
        local d = math.sqrt((p.x - b.x) ^ 2 + (p.y - b.y) ^ 2 + (p.z - b.z) ^ 2)
        text = text .. string.format(", %.0f m from the buyer", d / metre)
    end
    return text
end

---Makes a laden wreck by the player and examines it: the test source offers the lead.
function MissionsTest:offerLead()
    local ore = itemSomeoneBuys()
    self:check(ore ~= nil, "a friendly station buys an item")
    if not ore then return self:finish() end
    self.wreck = makeWreck("Mission Lead", ore)
    local ship = PlayerManager:getShip()
    -- What the lead is to read off the wreck: the most valuable thing in it.
    local top = QueryKinds.get("wreck").props.cargoTop.get(self.wreck, Query.context({ player = ship }))
    WorldEvents:report("Examined", { by = ship, entity = self.wreck })
    local leads = missionsOf("TestLead")
    local buyers = top and Query.select({ kind = "station",
        where = { { "buys", item = top, atLeast = 1 }, { "hostileToPlayer", is = false } } }, Query.context({ player = ship }))
    self:check(#leads == 1, "examining the wreck offers one lead (%d; its top cargo %s of %s; %d stations buy it)",
        #leads, tostring(top), tostring(ore), buyers and #buyers or 0)
    self.lead = leads[1]
    if not self.lead then return self:finish() end
    local data = MissionManager:dataOf(self.lead)
    local view = MissionManager:viewOf(self.lead)
    self.buyer = view.ctx.roles.buyer
    self:check(self.buyer ~= nil and data.bound.buyer and data.bound.buyer.id == self.buyer.id, "the buyer is bound and kept")
    self:check(data.bound.ghost == nil, "the optional role that found nothing is unbound")
    local kinds = {}
    for _, step in ipairs(data.steps) do kinds[#kinds + 1] = step.kind end
    self:check(table.concat(kinds, ",") == "Reach,Use,Collect,Dock,Deliver",
        "the step about the unbound role is left out, and reaching the wreck added a step (%s)", table.concat(kinds, ","))
    self:check(data.steps[1].done and currentKind(self.lead) == "Use", "the wreck in reach is reached at once")
    self.item = data.steps[3].item
    self:check(self.item ~= nil and self.item == top and data.steps[5].item == top,
        "the cargo's item was read when the lead was made")
    InventoryManager:remove(hold(), self.item, InventoryManager:count(hold(), self.item))
    self:check(MissionSystem:tracked() == self.lead, "the first mission is tracked")
    self:check(MissionManager:title(view) == "Wreck of Mission Lead", "the title names the wreck (%s)",
        MissionManager:title(view))

    WorldEvents:report("Examined", { by = ship, entity = self.wreck })
    self:check(#missionsOf("TestLead") == 1, "the same wreck offers no second lead")
    WorldEvents:report("PlayerUsed", { action = "something else" })
    self:check(currentKind(self.lead) == "Use", "another action does not do the step")
    WorldEvents:report("PlayerUsed", { action = "testLogRead" })
    self:check(currentKind(self.lead) == "Collect", "using the action does it")

    -- Notices wait while the player is in a fight.
    DamageEvents:report(ship.id, nil, 1)
    self:check(MissionSystem:inFight() and MissionSystem:nextNotice() == nil, "notices wait in a fight")
    MissionSystem.lastFightAt = -math.huge
    local notices = drainNotices()
    self:check(#notices == 3 and notices[1]:match("^new:") and notices[2] == "step:Go to Wreck of Mission Lead"
        and notices[3] == "step:Read the wreck's log", "the notices come after (%s)", table.concat(notices, " | "))

    -- Room for the cargo, whatever it weighs.
    hold():setCapacity(hold():getCapacity() + 2 * (require('Shared.Registries.Items'):getDefinition(self.item).mass or 1))
    self:check(InventoryManager:add(hold(), self.item, 2), "the cargo goes into the hold")
    self:go("collect")
end

---Saves and loads the game with the lead waiting at its Dock step.
function MissionsTest:saveMidway()
    self:check(true, "collecting the cargo is seen on the clock")
    self.before = { step = MissionManager:dataOf(self.lead).current }
    self.buyerName = QueryKinds.get("station").props.name.get(self.buyer)
    self:check(self:saveGame(SLOT, { now = true, quiet = true }), "the game saves")
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    self:go("loading")
end

function MissionsTest:checkLoaded()
    local leads = missionsOf("TestLead")
    self:check(#leads == 1, "the lead comes back with the save (%d)", #leads)
    self.lead = leads[1]
    if not self.lead then return self:finish() end
    local data = MissionManager:dataOf(self.lead)
    local view = MissionManager:viewOf(self.lead)
    self:check(data:isActive() and data.current == self.before.step and currentKind(self.lead) == "Dock",
        "it is at the step it was")
    self.buyer = view.ctx.roles.buyer
    self.wreck = view.ctx.roles.wreck
    self:check(not MissionManager.runnable({ kind = "NoSuchKind", steps = {} })
        and not MissionManager.runnable({ kind = "TestLead", steps = { { kind = "NoSuchStep" } } })
        and MissionManager.runnable(data), "a mission of a kind or step kind this build lacks is not runnable")
    local stationName = QueryKinds.get("station").props.name
    self:check(self.buyer ~= nil and stationName.get(self.buyer) == self.buyerName, "its buyer is found again (%s)",
        tostring(self.buyerName))
    self:check(self.wreck ~= nil and Registry:hasEntity(self.wreck), "its wreck is found again")
    self:check(data.steps[3].item == self.item, "its steps keep their item")
    self:check(MissionSystem:tracked() == self.lead, "it is still tracked")
    self:check(InventoryManager:count(hold(), self.item) >= 2, "the hold still has the cargo")
    if self.wreck then
        WorldEvents:report("Examined", { by = PlayerManager:getShip(), entity = self.wreck })
        self:check(#missionsOf("TestLead") == 1, "the loaded wreck offers no second lead")
    end
    if not self.buyer then return self:finish() end
    -- By the buyer: in reach of its port.
    local body = self.buyer:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, r = body:getPos(), body:getBoundingRadius()
    PlayerManager:getShip():get(PhysicsComponents.RigidBody):getRigidBody():setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
    self:go("reach")
end

function MissionsTest:deliver()
    self:check(currentKind(self.lead) == "Deliver", "docking at the buyer does the Dock step (%s)", tostring(currentKind(self.lead)))
    self:check(MissionSystem.listening.Traded ~= nil, "a Deliver step listens to trades")
    local sold = PlayerTrade:sell(self.buyer, self.item, 1)
    self:check(sold == 1, "the cargo sells at the buyer (%d)", sold)
    local data = MissionManager:dataOf(self.lead)
    self:check(data.status == "complete" and data.endedAt ~= nil, "selling it completes the lead (%s)", data.status)
    self:check(MissionSystem:tracked() == nil, "nothing is tracked once it ends")
    local notices = drainNotices()
    self:check(#notices == 3 and notices[3] == "end:complete", "the step and end notices are queued (%s)",
        table.concat(notices, " | "))

    -- A lead whose wreck goes, and one dropped.
    self.watched = makeWreck("Mission Watch")
    self.watch = MissionSources:offer("Test", { kind = "TestWatch", key = self.watched, given = { wreck = self.watched } })
    local dropped = MissionSources:offer("Test", { kind = "TestWatch", key = "test:dropped", given = { wreck = self.watched } })
    self:check(self.watch ~= nil and dropped ~= nil, "a source offers missions by an entity and by a name")
    self:check(MissionSources:offer("Test", { kind = "TestWatch", key = "test:dropped", given = { wreck = self.watched } }) == nil,
        "a name offers once")
    self:check(MissionSystem:tracked() == self.watch, "the oldest running mission is tracked")
    MissionSystem:drop(dropped)
    self:check(MissionManager:dataOf(dropped).status == "dropped", "a dropped mission is dropped")
    WreckSystem:remove(self.watched, "cleared")
    self:go("cold")
end

function MissionsTest:checkCold()
    local data = MissionManager:dataOf(self.watch)
    self:check(data.status == "cold", "a lead whose wreck is gone goes cold (%s)", data.status)
    self:check(MissionSystem:tracked() == nil, "nothing is left to track")
    self:check(#MissionManager:all(false) == 3, "the ended missions are kept as the done list")
    -- (Other systems may listen to trades for their own ends: the live history does.)
    self:check(MissionSystem.listening.Traded == nil, "with no mission running, the missions do not listen to trades")
    self:checkPanel()
    self:checkToldCard()
    self:checkLongText()
    self:checkCaptureSteps()
    self:finish()
end

---Where there is no room for a card (over the docked screens), its heading is told, once.
function MissionsTest:checkToldCard()
    local cards = require('Modules.UI.Systems.MissionRenderSystem')
    drainNotices()
    cards.card = nil
    MissionSystem.notices[1] = { kind = "new", title = "A lead", text = "" }
    local told = {}
    local function tell(text) told[#told + 1] = text end
    self.drawCards(cards, 1920, 1080, tell)
    self.drawCards(cards, 1920, 1080, tell)
    self:check(#told == 1 and told[1] == "NEW MISSION: A lead", "a card is told once: %s", table.concat(told, " | "))
    cards.card = nil
end

---Long texts stay in their boxes: broken into lines that fit, up to a limit, and the last one then ends in "…".
function MissionsTest:checkLongText()
    local MapStyle = require('Modules.Map.MapStyle')
    MapStyle.setWindow(1920, 1080)
    local face, size, width = MapStyle.Font.Regular, 13, 448
    local font = MapStyle.font(face, size)
    local function fits(lines)
        for _, line in ipairs(lines) do
            if font:getSize2(line).x > width then return false end
        end
        return true
    end
    local long = string.rep("The convoy waits for you at the far end of the belt. ", 20)
    local all = MapStyle.wrap(long, face, size, width)
    self:check(#all > 4 and fits(all) and table.concat(all, " ") == long:gsub("%s+$", ""),
        "a long text is broken into lines that fit, with nothing lost (%d lines)", #all)
    local few = MapStyle.wrap(long, face, size, width, 4)
    self:check(#few == 4 and fits(few) and few[4]:sub(-3) == "…", "past its limit it ends in \"…\" (%s)", few[4])
    local word = string.rep("é", 200)
    local pieces = MapStyle.wrap(word, face, size, width)
    self:check(#pieces > 1 and fits(pieces) and table.concat(pieces) == word, "a word wider than a line is broken (%d)",
        #pieces)
    self:check(#MapStyle.wrap("One\nTwo", face, size, width) == 2, "a text's own line breaks stay")
    local cut = MapStyle.wrap("One\nTwo\nThree", face, size, width, 2)
    self:check(#cut == 2 and cut[2]:sub(-3) == "…", "a text cut at a line break says so (%s)", cut[2])
    self:check(MapStyle.fit("Short", face, size, width) == "Short" and fits({ MapStyle.fit(long, face, size, width) }),
        "one line keeps to its width")
end

---Ten missions at once: the panel's order and height, and their notices.
function MissionsTest:checkPanel()
    local MapMissions = require('Modules.Map.MapMissions')
    local MapStyle = require('Modules.Map.MapStyle')
    drainNotices()
    local wreck, offered = makeWreck("Mission List"), {}
    for i = 1, 10 do
        offered[i] = MissionSources:offer("Test",
            { kind = "TestWatch", key = "test:list:" .. i, given = { wreck = wreck } })
    end
    self:check(#offered == 10, "ten missions are offered (%d)", #offered)
    if #offered ~= 10 then return end
    local notice = MissionSystem:nextNotice()
    self:check(notice ~= nil and notice.title == "10 new missions" and MissionSystem:nextNotice() == nil,
        "their notices are one (%s)", notice and notice.title or "none")

    MissionSystem:track(offered[10])
    local listed = MapMissions.listed()
    self:check(#listed == 10 and listed[1] == offered[10] and listed[2] == offered[1] and listed[10] == offered[9],
        "the panel lists the tracked mission first, the rest oldest first")
    self:check(MissionManager:active()[1] == offered[1], "the running missions stay oldest first")

    MapStyle.setWindow(1920, 1080)
    local panel = { missionsOpen = true }
    local all = MapMissions.draw(panel, 0, 0, 380, true)
    local held = MapMissions.draw(panel, 0, 0, 380, true, false, 500)
    self:check(all > 500 and held <= 500, "the panel keeps to its room (%d of %d)", held, all)
end

---A bounty's target taken over on the way ends the mission from its Reach step (`endsOnCapture`):
---complete when another of the player's ships took it, cold when a stranger did. A plain Reach
---step (a wreck lead's raider) hears the same capture and stays, and the Destroy step after it is
---done by the player's fleet's capture, cold by a stranger's.
function MissionsTest:checkCaptureSteps()
    local at = playerPosition()
    local target = SpawnerSystem:spawnAgent({ kind = "Fighter", position = at })
    local fleet = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = PlayerManager:getPlayer(), position = at })
    local stranger = SpawnerSystem:spawnAgent({ kind = "Fighter", position = at })
    local view = { ctx = { player = PlayerManager:getShip(), roles = { target = target } } }
    local reach = MissionSteps.get("Reach")
    local bountyReach = { kind = "Reach", role = "target", endsOnCapture = true }
    local plainReach = { kind = "Reach", role = "target" }
    self:check(reach.heard(bountyReach, view, "Captured", { ship = target, by = stranger }) == "cold",
        "a bounty target taken over on the way by another ship goes cold")
    self:check(reach.heard(bountyReach, view, "Captured", { ship = target, by = fleet }) == "complete",
        "a bounty target taken over on the way by the player's fleet completes it")
    self:check(reach.heard(plainReach, view, "Captured", { ship = target, by = stranger }) == nil,
        "a plain Reach step does not end on a capture")
    local destroy = MissionSteps.get("Destroy")
    local step = { kind = "Destroy", role = "target" }
    self:check(destroy.heard(step, view, "Captured", { ship = target, by = fleet }) == "done",
        "a target taken over by another of the player's ships is destroyed for the mission")
    self:check(destroy.heard(step, view, "Captured", { ship = target, by = stranger }) == "cold",
        "a target taken over by a stranger goes cold")
end

return MissionsTest
