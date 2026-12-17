-- The fleet's groups (doc/script/player.md, "The fleet"): starts the game into the default scenario with
-- its economy, buys three ships at the shipyard and works the group keys through their real bindings
-- (the test answers the game's `Input` reads for the keys it presses; everything else reads the
-- devices). Checks that Ctrl+1 and Ctrl+2 make two groups that share a ship, that a digit picks a group
-- again and the same digit twice every ship, that the groups last through a save and a load, that on
-- the map's Command tab the digits pick groups (Shift+digit the modes) and a box picks the three ships
-- for the right-click menu, that the digits still switch views on the Map tab, and that a ship lost or
-- no longer the player's leaves its groups. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/FleetGroupsTest
--   LTHEORY_FLEET_SHOTS   a folder: a screenshot of the Command tab with the three ships picked

local Scenarios     = require('Config.Scenarios')
local Registry      = require('Core.ECS.Registry')
local Economy       = require('Modules.Economy.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet   = require('Modules.Player.Managers.PlayerFleet')
local FleetGroupKeys = require('Modules.Player.Managers.FleetGroupKeys')
local GameSave      = require('States.GameSave')
local Game          = require('States.App.LTheoryRedux')

---@class FleetGroupsTest: LimitTheoryRedux
local FleetGroupsTest = Subclass("FleetGroupsTest", Game)

local SHOTS = os.getenv('LTHEORY_FLEET_SHOTS')
local SLOT = "test-fleet-groups"
-- Frames a step waits for before the next, so a key's press and release are both read.
local STEP_FRAMES = 3
-- Frames any one step may wait for something (a crew, a save, a load) before it counts as failed.
local STEP_LIMIT = 3600

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
FleetGroupsTest.autostartScenario = scenario
FleetGroupsTest.autostartSeed = 1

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

local DIGIT = { [0] = Button.KeyboardKey0, Button.KeyboardKey1, Button.KeyboardKey2, Button.KeyboardKey3,
    Button.KeyboardKey4, Button.KeyboardKey5 }
local function tap(n) tapped[DIGIT[n]] = true end
local function ctrl(on) held[Button.KeyboardControlLeft] = on or nil end
local function shift(on) held[Button.KeyboardShiftLeft] = on or nil end

function FleetGroupsTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function FleetGroupsTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("FleetGroupsTest: saved %s", path)
end

function FleetGroupsTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("FleetGroupsTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("FleetGroupsTest: FAILED: " .. what, ...)
    end
    return ok
end

function FleetGroupsTest:finish()
    os.remove(GameSave.path(SLOT))
    Log.Info("FleetGroupsTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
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

---The ship in both groups 1 and 2, and those in only one of them.
local function shared()
    local one, two = PlayerFleet:group(1), PlayerFleet:group(2)
    local inOne = {}
    for _, s in ipairs(one) do inOne[s.id] = true end
    local both = {}
    for _, s in ipairs(two) do if inOne[s.id] then both[#both + 1] = s end end
    return both, one, two
end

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

-- Waits for their crews (the economy takes a bought ship on after a physics step).
steps[#steps + 1] = function(self)
    for _, ship in ipairs(self.ships) do if not PlayerFleet:owns(ship) then return end end
    self:check(#PlayerFleet:ownShips() == 3, "the fleet is the three ships (%d)", #PlayerFleet:ownShips())
    local a, b = self.ships[1], self.ships[2]
    PlayerFleet:select({ a, b })
    ctrl(true)
    tap(1)
    return true
end

steps[#steps + 1] = function(self)
    local a, b, c = self.ships[1], self.ships[2], self.ships[3]
    self:check(sameShips(PlayerFleet:group(1), { a, b }), "Ctrl+1 makes group 1 the two picked ships (%s)", names(PlayerFleet:group(1)))
    PlayerFleet:select({ b, c })
    tap(2)
    return true
end

steps[#steps + 1] = function(self)
    local a, b, c = self.ships[1], self.ships[2], self.ships[3]
    ctrl(false)
    self:check(sameShips(PlayerFleet:group(2), { b, c }), "Ctrl+2 makes group 2 the next two (%s)", names(PlayerFleet:group(2)))
    self:check(sameShips(PlayerFleet:group(1), { a, b }), "and group 1 keeps its ships")
    local g = PlayerFleet:groupsOf(b)
    self:check(#g == 2 and g[1] == 1 and g[2] == 2, "the ship they share is in both groups (%s)", table.concat(g, " "))
    PlayerFleet:select({})
    tap(1)
    return true
end

steps[#steps + 1] = function(self)
    local a, b, c = self.ships[1], self.ships[2], self.ships[3]
    self:check(sameShips(PlayerFleet:selected(), { a, b }) and PlayerFleet.selection.group == 1,
        "1 picks group 1 again (%s)", names(PlayerFleet:selected()))
    tap(2)
    return true
end

steps[#steps + 1] = function(self)
    local b, c = self.ships[2], self.ships[3]
    self:check(sameShips(PlayerFleet:selected(), { b, c }), "2 picks group 2 (%s)", names(PlayerFleet:selected()))
    -- The same digit again, at once.
    FleetGroupKeys.lastAt = FleetGroupKeys.clock
    tap(2)
    return true
end

steps[#steps + 1] = function(self)
    self:check(#PlayerFleet:selected() == 3, "2 twice picks every ship (%d)", #PlayerFleet:selected())
    -- An empty group picks nothing, and says so.
    FleetGroupKeys.lastGroup = nil
    tap(5)
    return true
end

steps[#steps + 1] = function(self)
    self:check(#PlayerFleet:selected() == 0, "an empty group picks no ship (%d)", #PlayerFleet:selected())
    self:check(self:saveGame(SLOT, { name = "FleetGroupsTest" }), "the game starts saving")
    return true
end

steps[#steps + 1] = function(self)
    if self.saveJob then return end
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    self.loading = true
    return true
end

steps[#steps + 1] = function(self)
    if self.loadJob or not self.playerShip then return end
    if #PlayerFleet:ownShips() < 3 then return end
    self:check(self.lastLoad ~= nil and not self.loadError, "the save loaded (%s)", tostring(self.loadError))
    local notes = self.lastLoad and self.lastLoad:reportLines() or {}
    self:check(#notes == 0, "the load has nothing to report (%s)", table.concat(notes, "; "))
    local both, one, two = shared()
    self:check(#one == 2 and #two == 2 and #both == 1, "after the load the groups are back: 1 has %d, 2 has %d, %d in both",
        #one, #two, #both)
    self:check(#PlayerFleet:selected() == 0, "and nothing is picked after the load")
    self.ships = { one[1] == both[1] and one[2] or one[1], both[1], two[1] == both[1] and two[2] or two[1] }
    -- The map, on the Command tab, framed round the three ships.
    self:setMapMode(2)
    self:toggleAssets()
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    local GameMenu = require("Modules.Map.GameMenu")
    if not (GameMenu.current == "command" and map.modeSet == "command") then return end
    map:scanBodies()
    local sx, sy, sz, n = 0, 0, 0, 0
    for _, e in ipairs(map.entries) do
        if e.own and e.kind == "ship" then
            local x, y, z = map:toMap(map.posOf(e))
            sx, sy, sz, n = sx + x, sy + y, sz + z, n + 1
        end
    end
    if n == 0 then return end
    local CommandMarks = require("Modules.Map.Command.CommandMarks")
    map.camera:set(sx / n, sy / n, sz / n, CommandMarks.toGame(40e3) * map.sysScale)
    map.follow = nil
    self.modeBefore = map.mode
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    tap(1)
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    local a, b = self.ships[1], self.ships[2]
    self:check(sameShips(PlayerFleet:selected(), { a, b }), "on the Command tab 1 picks group 1 (%s)", names(PlayerFleet:selected()))
    self:check(map.mode == self.modeBefore, "and leaves the command mode (%d)", map.mode)
    shift(true)
    tap(3)
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    shift(false)
    self:check(map.mode == 3, "Shift+3 picks the third command mode (%d)", map.mode)
    map:setMode(1)
    -- A box round the three ships' marks.
    local lx, ly, hx, hy = math.huge, math.huge, -math.huge, -math.huge
    local marks = 0
    for _, e in ipairs(map.entries) do
        if e.own and e.kind == "ship" and e.mx then
            local x, y = map.camera:project(e.mx, e.my, e.mz)
            if x then
                lx, ly, hx, hy = math.min(lx, x), math.min(ly, y), math.max(hx, x), math.max(hy, y)
                marks = marks + 1
            end
        end
    end
    if not self:check(marks == 3, "the three ships have marks on the map (%d)", marks) then return self:finish() end
    PlayerFleet:select({})
    map:endBox({ x = lx - 12, y = ly - 12, x2 = hx + 12, y2 = hy + 12, add = false })
    self:check(#PlayerFleet:selected() == 3, "a box round them picks the three (%d)", #PlayerFleet:selected())
    local fleet = map:menuShips()
    self:check(fleet ~= nil and #fleet == 3, "the menu is for the three ships (%d)", fleet and #fleet or 0)
    local rows = 0
    for _, item in ipairs(map:menuItems()) do
        if item[1]:find("^Orders, %d+ ships") then rows = rows + 1 end
    end
    self:check(rows >= 3, "and offers standing orders for them (%d rows)", rows)
    -- A shift click takes one out; a box too small to count (a click on empty space) picks none.
    local entry
    for _, e in ipairs(map.entries) do if e.own and e.kind == "ship" and e.entity == self.ships[3] then entry = e end end
    map:pickClick({ entry = entry }, true)
    self:check(#PlayerFleet:selected() == 2 and not PlayerFleet:isPicked(self.ships[3]), "a shift click takes a ship out (%d)",
        #PlayerFleet:selected())
    map:pickClick({ entry = entry }, true)
    self:check(PlayerFleet:isPicked(self.ships[3]), "and another puts it back")
    if SHOTS then
        map:selectEntity(self.ships[1], true)
        self.shot = string.format("%s/fleet-groups-command.png", SHOTS)
    end
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    map:endBox({ x = 5, y = 5, x2 = 6, y2 = 6, add = false })
    self:check(#PlayerFleet:selected() == 0, "a click on empty space picks none (%d)", #PlayerFleet:selected())
    require("Modules.Map.GameMenu").show("map")
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    if map.modeSet ~= "map" then return end
    PlayerFleet:select({ self.ships[1] })
    tap(4)
    return true
end

steps[#steps + 1] = function(self)
    local map = self:map()
    self:check(map.mode == 4, "on the Map tab 4 still switches the view's mode (%d)", map.mode)
    self:check(#PlayerFleet:selected() == 1 and PlayerFleet.selection.group == nil, "and picks no group")
    self:setMapMode(0)
    return true
end

-- Lost, and no longer the player's: either leaves its groups.
steps[#steps + 1] = function(self)
    local a, b, c = self.ships[1], self.ships[2], self.ships[3]
    PlayerFleet:select({ a, b, c })
    Registry:destroyEntity(c, Enums.Registry.EntityDestroyMode.DestroyChildren)
    local other
    for _, f in ipairs(SpawnerSystem:getFactions()) do
        if f.leader and f.leader.id ~= PlayerManager:getPlayer().id then other = f.leader end
    end
    if other then a:get(Economy.Ownership):setOwner(other.id) end
    self:check(other ~= nil, "another faction to hand a ship to")
    return true
end

steps[#steps + 1] = function(self)
    local b = self.ships[2]
    self:check(sameShips(PlayerFleet:group(2), { b }), "a lost ship leaves its group (%s)", names(PlayerFleet:group(2)))
    self:check(sameShips(PlayerFleet:group(1), { b }), "a ship no longer the player's leaves its group (%s)", names(PlayerFleet:group(1)))
    self:check(sameShips(PlayerFleet:selected(), { b }), "and neither is picked any more (%d)", #PlayerFleet:selected())
    return self:finish()
end

function FleetGroupsTest:onInput(data)
    Input = FakeInput
    local ok, err = pcall(Game.onInput, self, data)
    Input = RealInput
    for k in pairs(tapped) do tapped[k] = nil end
    if not ok then error(err, 0) end
    if self.done or not self.playerShip or self.historyTimelapse then return end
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

return FleetGroupsTest
