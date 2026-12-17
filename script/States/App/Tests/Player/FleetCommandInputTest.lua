-- The fleet's keys and feedback (doc/script/player.md, "The fleet"): starts the game into the default
-- scenario with its economy, buys two fighters for group 1 and a fighter and a hauler for group 2, and
-- spawns a tough marauder for the player to target. Works the group keys through their real bindings
-- and the mouse (the test answers the game's `Input` reads for the keys it holds and the mouse's
-- movement; everything else reads the devices). Checks that a tap of a digit only picks its group, that
-- holding it opens the order wheel for that group with what the ships can take now, that the order the
-- mouse points at goes to that group only and the lead ship answers, that the HUD's group strip shows
-- the groups and what they do, that letting go in the middle orders nothing, and that an empty group
-- opens no wheel. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/FleetCommandInputTest
--   LTHEORY_FLEET_SHOTS   a folder: screenshots of the wheel and the strip

local Scenarios         = require('Config.Scenarios')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local PhysicsComponents = require('Modules.Physics.Components')
local CoreComponents    = require('Modules.Core.Components')
local Economy           = require('Modules.Economy.Components')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet       = require('Modules.Player.Managers.PlayerFleet')
local PlayerAim         = require('Modules.Player.Managers.PlayerAim')
local FleetGroupKeys    = require('Modules.Player.Managers.FleetGroupKeys')
local HudFeeds          = require('Modules.UI.HudFeeds')
local Game              = require('States.App.LTheoryRedux')

---@class FleetCommandInputTest: LimitTheoryRedux
local FleetCommandInputTest = Subclass("FleetCommandInputTest", Game)

local SHOTS = os.getenv('LTHEORY_FLEET_SHOTS')
-- Frames a step waits for before the next, so a key's press and release are both read.
local STEP_FRAMES = 3
-- Frames any one step may wait for something (a crew, the wheel) before it counts as failed.
local STEP_LIMIT = 3600
-- Real seconds a held digit waits for the wheel (well past its hold time), and frames the mouse moves.
local OPEN_S, STEER_FRAMES = 3, 12
local clock = TimeStamp.Now()
local function now() return clock:getElapsed() end

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
FleetCommandInputTest.autostartScenario = scenario
FleetCommandInputTest.autostartSeed = 1

-- The test's keys: `held` ones read as down until let go, `tapped` ones for one frame; and the mouse's
-- movement this frame, in window pixels.
local held, tapped = {}, {}
local mouseDx, mouseDy = 0, 0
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
function FakeInput:isKeyboardCtrlDown() return RealInput:isKeyboardCtrlDown() end
local FakeMouse = nil
function FakeInput:mouse()
    if not FakeMouse then
        FakeMouse = forward(RealInput:mouse())
        function FakeMouse:delta() return { x = mouseDx, y = mouseDy } end
    end
    return FakeMouse
end

local DIGIT = { [0] = Button.KeyboardKey0, Button.KeyboardKey1, Button.KeyboardKey2, Button.KeyboardKey3,
    Button.KeyboardKey4, Button.KeyboardKey5 }

function FleetCommandInputTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function FleetCommandInputTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("FleetCommandInputTest: saved %s", path)
end

function FleetCommandInputTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("FleetCommandInputTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("FleetCommandInputTest: FAILED: " .. what, ...)
    end
    return ok
end

function FleetCommandInputTest:finish()
    held, tapped, mouseDx, mouseDy = {}, {}, 0, 0
    Log.Info("FleetCommandInputTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function agentOf(ship) return PeopleManager:commandOf(ship, Economy.EconomyAgent) end
local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end
local function commandOf(ship) local a = agentOf(ship) return a and a.command end

---The window pixels of `px` 1080p pixels (the wheel's units).
local function px(v) return v * Window:height() / 1080 end

---Moves the mouse toward the wheel's slot `i` of `n` (clockwise from the top), a step a frame.
local function towardSlot(i, n)
    local a = math.rad((i - 1) * 360 / n)
    mouseDx, mouseDy = px(40 * math.sin(a)), px(-40 * math.cos(a))
end

local function slotIndex(kind)
    for i, k in ipairs(PlayerFleet.WHEEL) do if k == kind then return i end end
end

local function wheel() return FleetGroupKeys.wheel end

-- The steps, one a call; a step returns true when done (nil: call it again next frame).
local steps = {}

-- The player by the shipyard, two fighters for group 1, a fighter and a hauler for group 2.
steps[#steps + 1] = function(self)
    local yard
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" then yard = station.entity end
    end
    if not yard then return end
    self.yard = yard
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
    local body = yard:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, r = body:getPos(), body:getBoundingRadius()
    self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
    local Items = require("Shared.Registries.Items")
    local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
    self.ships = {}
    for _, kind in ipairs({ "Fighter", "Fighter", "Fighter", "Hauler" }) do
        InventoryManager:add(yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
        self.ships[#self.ships + 1] = PlayerFleet:buy(yard, kind)
    end
    self:check(#self.ships == 4, "four ships are bought (%d)", #self.ships)
    return true
end

steps[#steps + 1] = function(self)
    for _, ship in ipairs(self.ships) do if not agentOf(ship) then return end end
    local s = self.ships
    self.one, self.two = { s[1], s[2] }, { s[3], s[4] }
    PlayerFleet:assignGroup(1, self.one)
    PlayerFleet:assignGroup(2, self.two)
    PlayerFleet:clearSelection()
    -- A tough marauder 3 km off, the player's target.
    local _, boss = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = 12, credits = 0 })
    local at = EntityPosition.Get(s[1])
    self.target = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = boss, economy = false,
        position = Position(at.x + units(3000), at.y, at.z) })
    local health = self.target:get(CoreComponents.Health)
    health:setMaxHealth(1e7)
    health:setCurrentHealth(1e7)
    PlayerAim:pick(self.target)
    self:check(PlayerAim:getPicked() == self.target, "the player targets a marauder")
    self:check(wheel() ~= nil, "the flight view gave the keys its order wheel")
    return true
end

-- A tap only picks.
steps[#steps + 1] = function(self)
    tapped[DIGIT[1]] = true
    self.since = now()
    return true
end

steps[#steps + 1] = function(self)
    if now() - self.since < FleetGroupKeys.HOLD_S * 3 then
        if wheel() and wheel().isOpen then self.tapOpened = true end
        return
    end
    self:check(PlayerFleet.selection.group == 1 and #PlayerFleet:selected() == 2, "a tap of 1 picks group 1 (%d ships)",
        #PlayerFleet:selected())
    self:check(not self.tapOpened, "and opens no wheel")
    local ordered = 0
    for _, ship in ipairs(self.ships) do if commandOf(ship) then ordered = ordered + 1 end end
    self:check(ordered == 0, "and orders nothing (%d ordered)", ordered)
    return true
end

-- Holding 1 opens the wheel for group 1; up is Attack; letting go there sends group 1 only.
steps[#steps + 1] = function(self)
    held[DIGIT[1]] = true
    self.since, self.steered = now(), 0
    return true
end

steps[#steps + 1] = function(self)
    local w = wheel()
    if not (w and w.isOpen) then
        if now() - self.since > OPEN_S then
            self:check(false, "holding 1 opens the order wheel")
            return self:finish()
        end
        return
    end
    if not self.wheelChecked then
        self.wheelChecked = true
        self:check(w.label == "Group 1" and w.count == 2, "holding 1 opens the order wheel for group 1 (%s, %d ships)",
            w.label, w.count)
        local byKind = {}
        for _, slot in ipairs(w.slots) do byKind[slot.kind] = slot end
        self:check(#w.slots == #PlayerFleet.WHEEL and byKind.attack and byKind.attack.enabled,
            "the wheel offers its %d orders, Attack among those they can take", #w.slots)
        self:check(byKind.resume and not byKind.resume.enabled, "Resume is dim with no order standing")
        self:check(byKind.attack and byKind.attack.hint and byKind.attack.hint:find("Engaging") ~= nil,
            "Attack says what it goes at (%s)", byKind.attack and tostring(byKind.attack.hint) or "-")
    end
    towardSlot(slotIndex("attack"), #w.slots)
    self.steered = self.steered + 1
    if self.steered < STEER_FRAMES then return end
    mouseDx, mouseDy = 0, 0
    local hovered = w:hovered()
    if not self.shotTaken then
        self:check(hovered and hovered.kind == "attack", "the mouse up points at Attack (%s)",
            hovered and hovered.kind or "none")
        self.shotTaken = true
        if SHOTS then self.shot = SHOTS .. "/fleet-order-wheel.png" end
        return
    end
    held[DIGIT[1]] = nil
    return true
end

steps[#steps + 1] = function(self)
    self.orderedAt = HudFeeds.time
    self:check(wheel() and not wheel().isOpen, "letting go closes the wheel")
    local s = self.ships
    self:check(commandOf(s[1]) == "attack" and commandOf(s[2]) == "attack", "group 1 takes the attack (%s, %s)",
        tostring(commandOf(s[1])), tostring(commandOf(s[2])))
    self:check(commandOf(s[3]) == nil and commandOf(s[4]) == nil, "group 2 doesn't (%s, %s)",
        tostring(commandOf(s[3])), tostring(commandOf(s[4])))
    local ack = PlayerFleet.lastAck and PlayerFleet.lastAck.text or ""
    self:check(ack:find("^Group 1, ") ~= nil and ack:find("engaging") ~= nil and ack:find("2 ships") ~= nil,
        "the lead ship answers: %s", ack)
    return true
end

-- The HUD's group strip shows both groups and what they do.
steps[#steps + 1] = function(self)
    -- A second of the HUD's time after the order: the strip has caught up, and the answer, shown for
    -- `PlayerFleet.ACK_S`, is still on it however slow the frames (counting frames, a busy machine
    -- read it after the answer had gone).
    if HudFeeds.time - self.orderedAt < 1 then return end
    local fleet = HudFeeds.fleet
    local byN = {}
    for _, g in ipairs(fleet and fleet.groups or {}) do byN[g.n] = g end
    self:check(byN[1] and byN[1].count == 2 and byN[1].doing:find("^attacking") ~= nil,
        "the strip: group 1, 2 ships, %s", byN[1] and byN[1].doing or "missing")
    self:check(byN[2] and byN[2].count == 2 and byN[2].doing == "standing orders",
        "the strip: group 2, 2 ships, %s", byN[2] and byN[2].doing or "missing")
    self:check(fleet and fleet.ack ~= nil, "the strip shows the answer: %s", fleet and tostring(fleet.ack) or "-")
    -- The strip waits 60 frames, which can take a few seconds in the background: the news came with
    -- the order, not since.
    self:check(HudFeeds:since("fleet") <= HudFeeds.time - self.orderedAt + 0.5,
        "the order is news for the HUD (%.1f s ago, the order %.1f s ago)", HudFeeds:since("fleet"),
        HudFeeds.time - self.orderedAt)
    if SHOTS then self.shot = SHOTS .. "/fleet-strip.png" end
    return true
end

-- Group 2 holds: the wheel's Hold slot, lower left.
steps[#steps + 1] = function(self)
    held[DIGIT[2]] = true
    self.since, self.steered = now(), 0
    return true
end

steps[#steps + 1] = function(self)
    local w = wheel()
    if w and w.isOpen then
        towardSlot(slotIndex("hold"), #w.slots)
        self.steered = self.steered + 1
    end
    if self.steered < STEER_FRAMES and now() - self.since < OPEN_S then return end
    mouseDx, mouseDy = 0, 0
    self:check(w and w.isOpen and w.label == "Group 2", "holding 2 opens the wheel for group 2 (%s)", w and w.label or "-")
    local hovered = w and w:hovered()
    self:check(hovered and hovered.kind == "hold", "the mouse points at Hold (%s)", hovered and hovered.kind or "none")
    held[DIGIT[2]] = nil
    return true
end

steps[#steps + 1] = function(self)
    local s = self.ships
    self:check(commandOf(s[3]) == "hold" and commandOf(s[4]) == "hold", "group 2 holds (%s, %s)",
        tostring(commandOf(s[3])), tostring(commandOf(s[4])))
    self:check(commandOf(s[1]) == "attack" and commandOf(s[2]) == "attack", "group 1 still attacks")
    local ack = PlayerFleet.lastAck and PlayerFleet.lastAck.text or ""
    self:check(ack:find("^Group 2, ") ~= nil and ack:find("holding here") ~= nil, "group 2's lead answers: %s", ack)
    return true
end

-- Letting go in the middle orders nothing.
steps[#steps + 1] = function(self)
    held[DIGIT[1]] = true
    self.since, self.steered = now(), 0
    return true
end

steps[#steps + 1] = function(self)
    local w = wheel()
    if not (w and w.isOpen) and now() - self.since < OPEN_S then return end
    self:check(w and w.isOpen and w:hovered() == nil, "the wheel opens with the pointer in the middle")
    self.before = PlayerFleet.lastAck and PlayerFleet.lastAck.text
    held[DIGIT[1]] = nil
    return true
end

steps[#steps + 1] = function(self)
    local s = self.ships
    self:check(wheel() and not wheel().isOpen, "letting go in the middle closes the wheel")
    self:check(commandOf(s[1]) == "attack" and commandOf(s[3]) == "hold", "and changes no order")
    self:check((PlayerFleet.lastAck and PlayerFleet.lastAck.text) == self.before, "and nobody answers")
    return true
end

-- An empty group opens no wheel.
steps[#steps + 1] = function(self)
    held[DIGIT[5]] = true
    self.since, self.steered = now(), 0
    return true
end

steps[#steps + 1] = function(self)
    if wheel() and wheel().isOpen then self.emptyOpened = true end
    if now() - self.since < FleetGroupKeys.HOLD_S * 4 then return end
    held[DIGIT[5]] = nil
    self:check(not self.emptyOpened, "holding an empty group's digit opens no wheel")
    return true
end

-- Resume everything; the strip goes back to standing orders.
steps[#steps + 1] = function(self)
    local result = PlayerFleet:command(self.ships, "resume", nil, "All ships")
    self:check(#result.ordered == 4, "all four resume (%d)", #result.ordered)
    return self:finish()
end

function FleetCommandInputTest:onInput(data)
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

return FleetCommandInputTest
