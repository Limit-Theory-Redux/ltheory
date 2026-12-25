--[[
CommsLogTest: checks what the HUD shows of the radio (HudFeeds:updateComms and
the `comms-log` element), without a game: calls are put in the radio's list and
the clock is moved by the test.

- The feed holds the latest calls, oldest first, `COMMS_MAX` at most, each for
  `COMMS_S`; only a distress call has a distance.
- A new call is news (`radio`), the same one a refresh later isn't.
- The Radio Calls setting: all, only the important ones, or none.
- The element takes the HUD sample's calls, and none.

Logs "CommsLogTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local HudElement = require('UI.HmGui.Components.Hud.HudElement')
local HudSample = require('UI.HmGui.Components.Hud.HudSample')
local HudFeeds = require('Modules.UI.HudFeeds')
local Radio = require('Modules.Comms').Radio
local SimClock = require('Shared.Helpers.SimClock')
require('UI.HmGui.Components.Hud.Elements.TextElements')

---@class CommsLogTest: Application
local CommsLogTest = Subclass("CommsLogTest", Application)

function CommsLogTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("CommsLogTest: FAILED: " .. what, ...)
    end
end

---Someone speaks now.
function CommsLogTest:call(name, priority, channel)
    self.id = self.id + 1
    Radio.calls[#Radio.calls + 1] = { id = self.id, kind = "test", channel = channel or "traffic", priority = priority,
        name = name, text = "Words.", at = SimClock.time, stance = "neutral", distance = 5000 }
end

---Lets `seconds` pass and refreshes the feed: the names in it, oldest first.
local function names(seconds)
    SimClock.time = SimClock.time + seconds
    HudFeeds.time = HudFeeds.time + seconds
    HudFeeds:updateComms()
    local list = {}
    for i, call in ipairs(HudFeeds.comms or {}) do list[i] = call.name end
    return table.concat(list, " ")
end

function CommsLogTest:checkFeed()
    self:check(names(0) == "" and HudFeeds.comms == nil, "without a call the feed is nil")
    self:call("A", 1)
    self:check(names(1) == "A" and HudFeeds:since("radio") == 0, "a call is shown, and is news")
    names(2)
    self:check(HudFeeds:since("radio") == 2, "once")
    self:call("B", 3, "distress")
    self:check(names(1) == "A B", "the newest is last")
    self:check(HudFeeds.comms[1].distance == nil and HudFeeds.comms[2].distance == 5000,
        "a distress call tells how far off it is, another call doesn't")
    self:check(names(HudFeeds.COMMS_S - 3) == "B", "a call goes after its time: %s", names(0))
    for _, name in ipairs({ "C", "D", "E", "F", "G" }) do self:call(name, 1) end
    self:check(names(0) == "E F G", "the latest %d: %s", HudFeeds.COMMS_MAX, names(0))
end

function CommsLogTest:checkSetting()
    names(100)
    self:call("Traffic", 1)
    self:call("Fight", 2)
    self:call("Help", 3)
    self:check(names(0) == "Traffic Fight Help", "all: %s", names(0))
    GameState.ui.hudRadio = "important"
    self:check(names(0) == "Fight Help", "important only: %s", names(0))
    GameState.ui.hudRadio = "off"
    self:check(HudFeeds.comms ~= nil and names(0) == "" and HudFeeds.comms == nil, "off: none")
    GameState.ui.hudRadio = "all"
end

function CommsLogTest:onInit()
    self.passed, self.failed, self.id = 0, 0, 0
    self.setting = GameState.ui.hudRadio
    GameState.ui.hudRadio = "all"
    Radio:clear()
    HudFeeds:clear()
    self:checkFeed()
    self:checkSetting()
    GameState.ui.hudRadio = self.setting
    self.log = HudElement.create("comms-log", { scale = HudElement.scale, visible = function() return true end })
    self.feeds, self.frames = HudSample.feeds(), 0
end

function CommsLogTest:onRender()
    self.frames = self.frames + 1
    if self.frames > 2 then self.feeds.comms = nil end
    local ok, problem = pcall(function() self.log:update(self.feeds, 0) end)
    if self.frames == 1 or not ok then self:check(ok, "the element takes the calls: %s", tostring(problem)) end
    if self.frames < 5 then return end
    Log.Info("CommsLogTest: %d checks passed, %d failed", self.passed, self.failed)
    if self.failed > 0 then error("CommsLogTest failed") end
    self:quit()
end

return CommsLogTest
