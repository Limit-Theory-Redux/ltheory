-- The Command screen's list and its wings (doc/script/map.md, "Command"): starts the game into the default scenario
-- with its economy, buys three ships, opens the Command tab and works the list through the map's own input (the test
-- answers the game's `Input` reads for its keys and its pointer; everything else reads the devices). Checks the
-- list's rows, what clicks with Shift and Ctrl pick, that a faction hunting the player shows red, that a wing is made from picked ships and named by typing, that a ship dragged onto it joins it and one
-- dropped on "no wing" leaves, that the menus offer what they should, that joining, changing numbers and ending a wing
-- keep every ship, that an order goes to the whole wing, that Expand, a fold, a pin and the names last through a
-- save, that a right click on a free spot of the system offers to build a station there and puts one on the Projects
-- screen without starting it, that a ship says why it waits, that a battle's window draws a made-up battle with the player's side first, and
-- that the system's overview opens at its name. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Map/CommandListTest
--   LTHEORY_COMMAND_LIST_SHOTS   a folder: a screenshot of the list narrow and wide, a drag, a menu, Build here, a battle, the overview

local Scenarios     = require('Config.Scenarios')
local Registry      = require('Core.ECS.Registry')
local Economy       = require('Modules.Economy.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet   = require('Modules.Player.Managers.PlayerFleet')
local PlayerWings   = require('Modules.Player.Managers.PlayerWings')
local PlayerAssets  = require('Modules.Player.Managers.PlayerAssets')
local PlayerOperations = require('Modules.Player.Managers.PlayerOperations')
local ConstructionSites = require('Modules.Construction.Managers.ConstructionSites')
local StationEconomies = require('Shared.Definitions.StationEconomyDefs')
local Celestial     = require('Modules.CelestialObjects.Components')
local Reputation    = require('Modules.Factions.Managers.Reputation')
local BattleReports = require('Modules.Player.Managers.BattleReports')
local CommandList   = require('Modules.Player.Managers.CommandList')
local MapOutliner   = require('Modules.Map.MapOutliner')
local MapBattles    = require('Modules.Map.MapBattles')
local GameMenu      = require('Modules.Map.GameMenu')
local GameSave      = require('States.GameSave')
local Game          = require('States.App.LTheoryRedux')

---@class CommandListTest: LimitTheoryRedux
local CommandListTest = Subclass("CommandListTest", Game)

local SHOTS = os.getenv('LTHEORY_COMMAND_LIST_SHOTS')
local SLOT = "test-command-list"
-- Frames a step waits for before the next, so a key's press and release are both read.
local STEP_FRAMES = 3
-- Frames any one step may wait for something (a crew, a save, a load) before it counts as failed.
local STEP_LIMIT = 3600

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
CommandListTest.autostartScenario = scenario
CommandListTest.autostartSeed = 1

-- The test's keys: `held` ones read as down until let go, `tapped` ones for one frame.
local held, tapped = {}, {}
local RealInput = Input

local function forward(real)
    return setmetatable({}, { __index = function(_, k)
        local v = real[k]
        if type(v) == 'function' or type(v) == 'cdata' then
            return function(_, ...) return v(real, ...) end
        end
        return v
    end })
end

local FakeInput = forward(RealInput)
-- Where the test holds the pointer, or nil: where it is.
local pointer
local FakeMouse
function FakeInput:mouse()
    if not FakeMouse then
        FakeMouse = forward(RealInput:mouse())
        function FakeMouse:position() return pointer or RealInput:mouse():position() end
    end
    return FakeMouse
end
function FakeInput:getValue(button)
    if held[button] or tapped[button] then return 1 end
    return RealInput:getValue(button)
end
function FakeInput:isDown(button) return held[button] or tapped[button] or RealInput:isDown(button) end
function FakeInput:isPressed(button) return tapped[button] or RealInput:isPressed(button) end
function FakeInput:isKeyboardCtrlDown() return held[Button.KeyboardControlLeft] or RealInput:isKeyboardCtrlDown() end
function FakeInput:isKeyboardShiftDown() return held[Button.KeyboardShiftLeft] or RealInput:isKeyboardShiftDown() end
local FakeKeyboard = nil
function FakeInput:keyboard()
    if not FakeKeyboard then
        FakeKeyboard = forward(RealInput:keyboard())
        function FakeKeyboard:isDown(button)
            if button == KeyboardButton.ShiftLeft and held[Button.KeyboardShiftLeft] then return true end
            if button == KeyboardButton.ControlLeft and held[Button.KeyboardControlLeft] then return true end
            return RealInput:keyboard():isDown(button)
        end
    end
    return FakeKeyboard
end


function CommandListTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function CommandListTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("CommandListTest: saved %s", path)
end

function CommandListTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("CommandListTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("CommandListTest: FAILED: " .. what, ...)
    end
    return ok
end

function CommandListTest:finish()
    os.remove(GameSave.path(SLOT))
    pointer = nil
    Log.Info("CommandListTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---Whether `list` holds exactly the ships `want` (in any order).
local function sameShips(list, want)
    if #list ~= #want then return false end
    local ids = {}
    for _, s in ipairs(list) do ids[s.id] = true end
    for _, s in ipairs(want) do if not ids[s.id] then return false end end
    return true
end

local function names(list)
    local out = {}
    for _, s in ipairs(list) do out[#out + 1] = tostring(s) end
    return table.concat(out, ", ")
end

local LEFT, RIGHT = Button.MouseLeft, Button.MouseRight

---The rows of the list now.
local function model(map) return MapOutliner.model(map.overlay) end

---The button drawn for the row `key`.
local function buttonOf(map, key)
    for _, b in ipairs(map.overlay.ui.buttons) do
        if b.list and b.row and b.row.key == key then return b end
    end
    return nil
end

---The pointer's place on a row, clear of a wing's caret.
local function onRow(map, key)
    local b = buttonOf(map, key)
    return b and Vec2f(b.x + b.w * 0.4, b.y + b.h * 0.5) or nil
end

---The menu row whose label starts with `label`.
local function itemOf(items, label)
    for _, item in ipairs(items) do if item[1]:sub(1, #label) == label then return item end end
    return nil
end

local function key(ship) return CommandList.assetKey(ship) end

-- The steps, one a call; a step returns true when done (nil: call it again next frame).
local steps = {}

-- Buys three ships at the shipyard (stocking a hull before each, as Testbeds/PlayerFleet does).
steps[#steps + 1] = function(self)
    local yard
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" then yard = station.entity end
    end
    if not yard then return end
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
    local Items = require("Shared.Registries.Items")
    local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
    self.ships = {}
    for _, kind in ipairs({ "Hauler", "Fighter", "Hauler" }) do
        InventoryManager:add(yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
        self.ships[#self.ships + 1] = PlayerFleet:buy(yard, kind)
    end
    self:check(#self.ships == 3, "three ships are bought (%d)", #self.ships)
    if #self.ships < 3 then return self:finish() end
    return true
end

-- Waits for their crews, then opens the Command tab.
steps[#steps + 1] = function(self)
    for _, ship in ipairs(self.ships) do if not PlayerFleet:owns(ship) then return end end
    self:setMapMode(2)
    self:toggleAssets()
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    if not (GameMenu.current == "command" and map.modeSet == "command") or map:sweepProgress() < 1 then return end
    local m = model(map)
    self:check(m.ships == 3, "the list counts the three ships (%d)", m.ships)
    for i, ship in ipairs(self.ships) do self:check(buttonOf(map, key(ship)) ~= nil, "ship %d has a row", i) end
    self:check(#PlayerWings:list() == 0, "there is no wing yet")
    if SHOTS then self.shot = SHOTS .. "/command-list-start.png" end
    -- A right click on an empty spot of the list offers an empty wing.
    map:openListMenu(nil, 100, 100)
    self:check(itemOf(map.menu.items(), "Create wing") ~= nil, "the list's own menu makes a wing")
    map.menu = nil
    -- The ships' rows from the top.
    self.listed = {}
    for _, row in ipairs(m.rows) do if row.kind == "ship" then self.listed[#self.listed + 1] = row.entity end end
    return #self.listed == 3
end

---A click on a row with a key held, by the mouse, and what is picked then (`want`: places in the list from the top).
local function clicks(at, modifier, want, what)
    steps[#steps + 1] = function(self)
        pointer = onRow(self:map(), key(self.listed[at]))
        if not pointer then return end
        if modifier then held[modifier] = true end
        held[LEFT], tapped[LEFT] = true, true
        return true
    end
    steps[#steps + 1] = function()
        held[LEFT] = nil
        return true
    end
    steps[#steps + 1] = function(self)
        if modifier then held[modifier] = nil end
        local ships = {}
        for _, i in ipairs(want) do ships[#ships + 1] = self.listed[i] end
        self:check(sameShips(PlayerFleet:selected(), ships), "%s (%s)", what, names(PlayerFleet:selected()))
        return true
    end
end
clicks(1, nil, { 1 }, "a click picks one ship")
clicks(3, Button.KeyboardShiftLeft, { 1, 2, 3 }, "a Shift click picks all from there to it")
clicks(2, Button.KeyboardShiftLeft, { 1, 2 }, "another one nearer picks fewer, from the same row")
clicks(3, Button.KeyboardControlLeft, { 1, 2, 3 }, "a Ctrl click adds one")
clicks(1, Button.KeyboardControlLeft, { 2, 3 }, "and takes a picked one out")
-- Picked elsewhere since, the range goes from there.
steps[#steps + 1] = function(self)
    PlayerFleet:select({ self.listed[2] })
    return true
end
clicks(1, Button.KeyboardShiftLeft, { 1, 2 }, "after a pick on the map a Shift click goes from that ship")

-- A faction that hunts the player: its station is an enemy's in every mode of Command.
steps[#steps + 1] = function(self)
    local map = self:map()
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    local HOSTILE = require("Modules.Map.Command.CommandMarks").HOSTILE
    local entry
    for _, e in ipairs(map.entries) do
        if e.kind == "station" and not e.own and e.stance and e.stance ~= "hostile" and FactionManager:factionOf(e.entity) then entry = e end
    end
    if not self:check(entry ~= nil, "the map has a station of a faction at peace") then return self:finish() end
    local function red(mode)
        local out = { r = 0, g = 0, b = 0, a = 1 }
        mode.body(map.data, entry, out)
        if out.r == HOSTILE[1] and out.g == HOSTILE[2] and out.a >= 1 then return true end
        local ringed = false
        mode.zones(map, function(z) ringed = ringed or z.at == entry and z.color[1] == HOSTILE[1] and z.color[2] == HOSTILE[2] end)
        return ringed
    end
    local before = 0
    for _, mode in ipairs(map.modes) do if red(mode) then before = before + 1 end end
    self:check(before == 0, "it is not marked as an enemy's (%d modes)", before)
    local hunts, faction = FactionManager.hunts, FactionManager:factionOf(entry.entity)
    FactionManager:setHunts({ [FactionManager:teamOf(self.playerShip)] = { [faction.id] = true } })
    map:scanBodies()
    entry = map:entryOf(entry.entity)
    self:check(entry.stance == "hostile", "hunted by its faction the map shows it hostile (%s)", tostring(entry.stance))
    for _, mode in ipairs(map.modes) do self:check(red(mode), "%s marks it red", mode.name) end
    FactionManager:setHunts(hunts)
    map:scanBodies()
    pointer = onRow(map, key(self.ships[1]))
    return pointer ~= nil
end

-- A click on a row picks its ship; a wing of it and the second is made and named by typing.
steps[#steps + 1] = function(self)
    held[LEFT], tapped[LEFT] = true, true
    return true
end

steps[#steps + 1] = function(self)
    held[LEFT] = nil
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    local a, b = self.ships[1], self.ships[2]
    self:check(sameShips(PlayerFleet:selected(), { a }), "a click on a row picks its ship (%s)", names(PlayerFleet:selected()))
    map:createWing({ a, b })
    self:check(sameShips(PlayerFleet:group(1), { a, b }), "Create wing makes wing 1 of the two (%s)", names(PlayerFleet:group(1)))
    self:check(map:capturesKeys() and map.typing ~= nil, "and its name can be typed at once")
    tapped[Button.KeyboardO] = true
    return true
end

steps[#steps + 1] = function(self)
    tapped[Button.KeyboardR] = true
    return true
end

steps[#steps + 1] = function(self)
    tapped[Button.KeyboardE] = true
    return true
end

steps[#steps + 1] = function(self)
    tapped[Button.KeyboardEnter] = true
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    self:check(PlayerWings:nameOf(1) == "ore", "the typed name is the wing's (%s)", PlayerWings:nameOf(1))
    self:check(not map:capturesKeys(), "and Enter ends the typing")
    PlayerWings:rename(1, "Ore wing")
    self:check(map:listPick() ~= nil and map:listPick().wing == 1, "the card shows the wing")
    self.start, self.goal = onRow(map, key(self.ships[3])), onRow(map, CommandList.wingKey(1))
    if not self:check(self.start ~= nil and self.goal ~= nil, "the wing and the third ship have rows") then return self:finish() end
    pointer = self.start
    return true
end

-- The third ship is dragged onto the wing.
steps[#steps + 1] = function(self)
    held[LEFT], tapped[LEFT] = true, true
    return true
end

steps[#steps + 1] = function(self)
    pointer = self.goal
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    if not self:check(map.drag ~= nil, "moved with the button held, the ship is dragged") then return self:finish() end
    -- The rows stand elsewhere while ships are dragged: the pinned group shows.
    pointer = onRow(map, CommandList.wingKey(1))
    if SHOTS then self.shot = SHOTS .. "/command-list-drag.png" end
    return pointer ~= nil
end

steps[#steps + 1] = function(self)
    held[LEFT] = nil
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    local a, b, c = self.ships[1], self.ships[2], self.ships[3]
    self:check(map.drag == nil and sameShips(PlayerFleet:group(1), { a, b, c }), "dropped on the wing it joins it (%s)",
        names(PlayerFleet:group(1)))
    self:check(sameShips(PlayerFleet:selected(), { a, b, c }), "and is picked with it, as the wing was (%s)",
        names(PlayerFleet:selected()))
    -- Out of its wing again, and the menu of a ship.
    local m = model(map)
    local drop = map:dropOn({ ships = { c }, name = "c" }, { kind = "nowing", key = "nowing", name = "" })
    self:check(drop ~= nil, "a ship can be dropped to be in no wing")
    if drop then drop.apply() end
    self:check(#PlayerFleet:groupsOf(c) == 0 and PlayerFleet:owns(c), "it leaves its wing and stays the player's")
    self:check(map:dropOn({ ships = { a }, name = "a" }, m.byKey[CommandList.wingKey(1)]) == nil, "a ship dropped on its own wing does nothing")
    local new = map:dropOn({ ships = { c }, name = "c" }, model(map).byKey[key(self.ships[1])])
    self:check(new ~= nil, "a ship can be dropped on one of a wing")
    map:openListMenu(model(map).byKey[key(c)], 300, 300)
    local items = map:menuItems()
    for _, label in ipairs({ "Create wing", "Move to wing", "Orders: ", "Follow me", "Pin to the top", "Fly the view to it" }) do
        self:check(itemOf(items, label) ~= nil, "the ship's menu offers %s", label)
    end
    map:openListMenu(model(map).byKey[CommandList.wingKey(1)], 300, 300)
    items = map.menu.items()
    for _, label in ipairs({ "Orders", "Rename", "Add ships", "Change number", "Pin to the top", "End wing" }) do
        self:check(itemOf(items, label) ~= nil, "the wing's menu offers %s", label)
    end
    if SHOTS then self.shot = SHOTS .. "/command-list-menu.png" end
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    map.menu = nil
    local a, b, c = self.ships[1], self.ships[2], self.ships[3]
    -- Orders go to every ship of the wing.
    PlayerFleet:command(PlayerFleet:group(1), "hold")
    self:check(PlayerFleet:commandOf(a) == "hold" and PlayerFleet:commandOf(b) == "hold", "an order goes to the whole wing")
    -- A ship says what it does and why, from what its captain noted.
    local AgentReasons = require("Modules.Economy.Managers.AgentReasons")
    local does, why = AgentReasons.of(b)
    self:check(does ~= nil and why == "your order", "an ordered ship says it is your order (%s: %s)", tostring(does), tostring(why))
    PlayerFleet:command(PlayerFleet:group(1), "resume")
    local agent = require("Modules.People.Managers.PeopleManager"):commandOf(c, Economy.EconomyAgent)
    local state, noted, about, orders, job = agent.state, agent.why, agent.whyAbout, agent.orders, agent.job
    agent.state, agent.job, agent.orders = Enums.EconomyAgentState.Waiting, nil, "trade"
    agent.why = AgentReasons.Why.NoWork
    does, why = AgentReasons.of(c)
    self:check(does == "waits" and why == "no trade here pays", "a trader without work says so (%s: %s)", tostring(does),
        tostring(why))
    agent.why = nil
    does, why = AgentReasons.of(c)
    self:check(does == "waits" and why == nil, "and without a known reason it gives none (%s)", tostring(why))
    agent.why, agent.whyAbout = AgentReasons.Why.GaveUp, self.ships[1].id
    local _, long, short = AgentReasons.of(c)
    self:check(long ~= nil and #long > #short and short == "gave up its flight", 
        "a long reason has a short form (%s: %s)", tostring(long), tostring(short))
    -- The narrow list tells a job in few words, with the goods' name as players read it.
    agent.state, agent.why = Enums.EconomyAgentState.DockingToBuy, nil
    agent.job = { kind = "trade", itemId = require("Shared.Registries.Items").RawMaterials.IronOre.id }
    PlayerAssets:rebuild()
    local row = model(map).byKey[key(c)]
    self:check(row ~= nil and row.short == "buying Iron Ore", "the narrow list says what it buys (%s)",
        tostring(row and row.short))
    agent.state, agent.why, agent.whyAbout, agent.orders, agent.job = state, noted, about, orders, job
    PlayerAssets:rebuild()
    -- A second wing, numbers changed, joined and ended: no ship is lost.
    local n = PlayerWings:create({ c })
    self:check(n == 2, "the next wing is wing 2 (%s)", tostring(n))
    PlayerWings:renumber(2, 5)
    self:check(sameShips(PlayerFleet:group(5), { c }) and #PlayerFleet:group(2) == 0, "a changed number takes the ships along")
    PlayerWings:join(5, 1)
    self:check(sameShips(PlayerFleet:group(1), { a, b, c }) and not PlayerWings:exists(5), "joined, its ships are in the other wing")
    PlayerWings:move({ c }, nil)
    CommandList:pin(CommandList.wingKey(1), true)
    CommandList:toggleFold("elsewhere")
    CommandList:setExpanded(true)
    map.overlay.infoOpen = false
    return true
end

steps[#steps + 1] = function(self)
    if SHOTS then self.shot = SHOTS .. "/command-list-wide.png" end
    local map = self:map()
    self:check(MapOutliner.width() > 500 * require("Modules.Map.MapStyle").scale, "Expand makes the list wide")
    local rows = model(map).rows
    self:check(rows[1] and rows[1].key == "pinned" and rows[2] and rows[2].wing == 1, "the pinned wing leads the list")
    CommandList:sortBy("name")
    local ok, err = pcall(model, map)
    self:check(ok, "the list sorts by a column (%s)", tostring(err))
    CommandList:sortBy("name")
    CommandList:sortBy("name")
    self:check(CommandList.sort == nil, "a third click on the column ends the sorting")
    for _, filter in ipairs({ "needs", "idle" }) do
        MapOutliner.setFilter(map.overlay, filter)
        local fine, why = pcall(model, map)
        self:check(fine, "the list shows only %s (%s)", filter, tostring(why))
    end
    MapOutliner.setFilter(map.overlay, nil)
    local moved = pcall(map.nextTrouble, map)
    self:check(moved, "the key to the next that needs the player works")
    return true
end

---A free spot of the system on the screen, one a station can be built at when there is any.
---@return Vec2f|nil
local function freeSpot(map)
    local other
    for i = 2, 14 do
        for j = 3, 13 do
            local x, y = Window:width() * i / 16, Window:height() * j / 16
            local _, _, _, at = map:cursorOnPlane(x, y)
            if at and not map:overControls(x, y) and not map:pickEntry(x, y) then
                local player = PlayerManager:getPlayer()
                local quote = ConstructionSites.quote({ owner = player, kind = "Outpost", position = at })
                if not quote.why then return Vec2f(x, y) end
                other = other or Vec2f(x, y)
            end
        end
    end
    return other
end

-- With no ship picked, a right click on a free spot offers to build a station there, once its realm lets the player.
steps[#steps + 1] = function(self)
    for planet in Registry:view(Celestial.Planet) do
        local holder = ConstructionSites.holderOf(planet)
        if holder then Reputation:raise(holder, 0.5) end
    end
    CommandList:setExpanded(false)
    PlayerFleet:select({})
    self:map().menu = nil
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    if not self:check(map:planeShown(), "Command shows the player's system") then return self:finish() end
    pointer = freeSpot(map)
    if not self:check(pointer ~= nil, "the map has a free spot") then return self:finish() end
    return true
end

steps[#steps + 1] = function()
    held[RIGHT], tapped[RIGHT] = true, true
    return true
end

steps[#steps + 1] = function()
    held[RIGHT] = nil
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    local row = map.menu and map.menu.items and itemOf(map.menu.items(), "Build here")
    if not self:check(row ~= nil, "a right click on it offers Build here") then return self:finish() end
    row[2]()
    local kinds = map.menu.items()
    self:check(#kinds == #ConstructionSites.kinds(), "it lists every kind of station (%d)", #kinds)
    local outpost = itemOf(kinds, "Outpost")
    self:check(outpost ~= nil and #outpost.hint > 0, "each with its price, or why not (Outpost: %s)",
        tostring(outpost and outpost.hint))
    if SHOTS then self.shot = SHOTS .. "/command-list-build.png" end
    return true
end

-- With too little money for the dearest kind, that one says so and the others keep their price.
steps[#steps + 1] = function(self)
    local map, player = self:map(), PlayerManager:getPlayer()
    local account = player:get(Economy.PlayerBankAccount)
    local _, _, _, at = map:cursorOnPlane(pointer.x, pointer.y)
    local least, most, dearest = math.huge, 0, nil
    for _, kind in ipairs(ConstructionSites.kinds()) do
        local quote = ConstructionSites.quote({ owner = player, kind = kind, position = at })
        least = math.min(least, quote.total)
        if quote.total > most then most, dearest = quote.total, kind end
    end
    self.credits = account:getAccountBalance()
    account:setAccountBalance(math.max(least + 1, most - 1))
    map:openKinds(at, pointer.x, pointer.y)
    local row = itemOf(map.menu.items(), StationEconomies[dearest].name)
    self:check(row ~= nil and not row.hint:match("credits$"), "one the player can't pay for says why (%s: %s)",
        dearest, tostring(row and row.hint))
    if SHOTS then self.shot = SHOTS .. "/command-list-build-short.png" end
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(self.credits)
    local _, _, _, at = map:cursorOnPlane(pointer.x, pointer.y)
    map:openKinds(at, pointer.x, pointer.y)
    itemOf(map.menu.items(), "Outpost")[2]()
    if SHOTS then self.shot = SHOTS .. "/command-list-build-start.png" end
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    local before = #PlayerOperations.operations
    local rows = map.menu.items()
    local _, _, _, at = map:cursorOnPlane(pointer.x, pointer.y)
    local quote = ConstructionSites.quote({ owner = PlayerManager:getPlayer(), kind = "Outpost", position = at })
    self:check((itemOf(rows, "Start: ") ~= nil) == (quote.why == nil), "the last step starts it when it can (%s, %s)",
        rows[1][1], tostring(quote.why))
    itemOf(rows, "Change it on the Projects screen")[2]()
    itemOf(rows, "Change it on the Projects screen")[2]()
    local op = PlayerOperations.operations[#PlayerOperations.operations]
    local task = op and PlayerOperations:task(op.steps[1])
    self:check(#PlayerOperations.operations == before + 1 and op.run == nil and task.stationKind == "Outpost",
        "changed on the Projects screen, it waits there once and does not start (%s)", PlayerOperations:operationName(op))
    self:check(PlayerOperations:placesFor(task)[1][1] == task.place, "where its spot is one of the places to choose")
    PlayerOperations:deleteOperation(op)
    PlayerOperations:deleteTask(task)
    map.menu, pointer = nil, nil
    return true
end

-- A battle the player knows of, made up: in the list and in its window, their side comes first.
steps[#steps + 1] = function(self)
    local map = self:map()
    CommandList:setExpanded(false)
    local now = require("Shared.Helpers.SimClock"):now()
    local function side(name, stance, strength, ships, own)
        return { name = name, stance = stance, low = strength, high = strength, ships = ships, arriving = 0, lost = 0,
            own = own }
    end
    local report = { id = 9999, at = now, source = "seen", x = 0, y = 0, z = 0, radius = 1, place = "a test",
        since = now - 60, sides = { side("Raiders", "hostile", 300, 7, 0), side("You", "own", 500, 4, 2) },
        balance = 0.375, change = 0, standing = 0, members = {},
        track = { { at = now - 60, balance = 0.5 }, { at = now, balance = 0.375 } } }
    BattleReports.reports[report.id] = report
    CommandList.changed = true
    local row = model(map).byKey["battle:" .. MapBattles.idOf(report)]
    self:check(row ~= nil and row.note == "4 against 7", "the list counts the player's side first (%s)",
        tostring(row and row.note))
    BattleReports.reports[report.id] = nil
    CommandList.changed = true
    local function kind(name, count, own)
        return { name = name, own = own == true, count = count, lost = 0, hull = 80, full = 100, strength = 1 }
    end
    map.battle = { id = report.id, report = report, details = {
        { hull = 0.7, shield = 0.4, rate = 90, unknown = 0, own = {},
            kinds = { kind("Fighter", 6), kind("Drone", 1) } },
        { hull = 0.9, shield = 0.6, rate = 140, unknown = 0, own = { self.playerShip, self.ships[2] },
            kinds = { kind("Frigate", 2), kind("Your ship", 1, true), kind("MiningBarge", 1) } } } }
    if SHOTS then self.shot = SHOTS .. "/command-list-battle.png" end
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    self:check(map.battle ~= nil and map.battle.over == true, "its window stays open once it is over")
    map.battle = nil
    CommandList:setExpanded(true)
    return true
end

-- The system's overview opens at its name, and closes when something is picked.
steps[#steps + 1] = function(self)
    local map = self:map()
    map.overlay.infoFor, map.overlay.infoPick = map.selected, map.listPicked
    map.overlay.infoOpen = true
    if SHOTS then self.shot = SHOTS .. "/command-list-info.png" end
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    self:check(map.overlay.infoOpen, "the system's overview stays open")
    map:pickRow(model(map).byKey[CommandList.wingKey(1)])
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    self:check(not map.overlay.infoOpen, "and gives its place to what is picked")
    self:check(self:saveGame(SLOT, { name = "CommandListTest" }), "the game starts saving")
    return true
end

steps[#steps + 1] = function(self)
    if self.saveJob then return end
    pointer = nil
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    return true
end

steps[#steps + 1] = function(self)
    if self.loadJob or not self.playerShip or #PlayerFleet:ownShips() < 3 then return end
    local notes = self.lastLoad and self.lastLoad:reportLines() or {}
    self:check(self.lastLoad ~= nil and not self.loadError and #notes == 0, "the save loads with nothing to report (%s)",
        table.concat(notes, "; "))
    self:check(PlayerWings:nameOf(1) == "Ore wing" and #PlayerFleet:group(1) == 2, "the wing is back with its name (%s, %d)",
        PlayerWings:nameOf(1), #PlayerFleet:group(1))
    self:check(CommandList.expanded and CommandList.folded.elsewhere == true and CommandList:isPinned(CommandList.wingKey(1)),
        "and the list as it was kept")
    PlayerWings:finish(1)
    self:check(#PlayerFleet:ownShips() == 3 and not PlayerWings:exists(1), "a wing that ends keeps its ships the player's")
    return self:finish()
end

function CommandListTest:onInput(data)
    Input = FakeInput
    local ok, err = pcall(Game.onInput, self, data)
    Input = RealInput
    for k in pairs(tapped) do tapped[k] = nil end
    if not ok then error(err, 0) end
    if self.done or not self.playerShip or self.historyTimelapse then return end
    -- A loading screen draws thousands of frames a second: they don't count against a step.
    if self.loadJob and not self.loadJob.done then return end
    self.frames = (self.frames or 0) + 1
    self.stepFrames = (self.stepFrames or 0) + 1
    if self.frames < 60 or self.stepFrames < STEP_FRAMES then return end
    self.step = self.step or 1
    local step = steps[self.step]
    if not step then return end
    if step(self) then
        self.step, self.stepFrames = self.step + 1, 0
    elseif self.stepFrames > STEP_LIMIT then
        self:check(false, "step %d in time", self.step)
        self:finish()
    end
end

return CommandListTest
