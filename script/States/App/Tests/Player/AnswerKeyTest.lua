-- Checks the answer key (`PlayerCalls:answer`) without a scene, with a key and calls of its own: a plain call is
-- said when the key goes down; one that can be talked over is said when the key is let go early, and talked over
-- once, saying nothing, when it is held; a key that went down on one call doesn't answer another that took its
-- place, nor one after `letGo`. Logs each failed check and ends with a failure exit code.
-- Design: doc/script/player.md ("Calls")
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Player/AnswerKeyTest
local Application = require("States.Application")
local PlayerCalls = require("Modules.Player.Managers.PlayerCalls")

---@class AnswerKeyTest: Application
local AnswerKeyTest = Subclass("AnswerKeyTest", Application)

function AnswerKeyTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("AnswerKeyTest: FAILED: " .. what, ...)
    end
end

---Plays a key's frames on what is offered: "p" goes down, "d" stays down, "h" is down long enough to be held,
---"r" is let go. A table in between is offered from there on, and "x" forgets the key.
---@return string said What was done, in order
function AnswerKeyTest:play(call, frames)
    local at
    local key = {
        isPressed = function() return at == "p" end,
        isHeld = function() return at == "h" end,
        isReleased = function() return at == "r" end,
    }
    self.said, self.offered = "", call
    PlayerCalls:letGo()
    for _, frame in ipairs(frames) do
        if type(frame) == "table" then
            self.offered = frame
        elseif frame == "x" then
            PlayerCalls:letGo()
        else
            at = frame
            PlayerCalls:answer(key)
        end
    end
    return self.said
end

---@param name string
---@param held boolean|nil It can be talked over
---@return PlayerCall
function AnswerKeyTest:call(name, held)
    local function say(what)
        return function()
            self.said = self.said .. what
            return true
        end
    end
    return { id = "test", text = name, verb = "agree", run = say(name), heldVerb = held and "talk",
        held = held and say(name .. "+") or nil }
end

function AnswerKeyTest:onInit()
    self.passed, self.failed = 0, 0
    PlayerCalls.current = function() return self.offered end
    local plain, other, talk = self:call("a"), self:call("b"), self:call("c", true)
    for _, case in ipairs({
        { "a plain call is said at once", plain, { "p", "d", "h", "r" }, "a" },
        { "a tap says it", talk, { "p", "d", "r" }, "c" },
        { "a held key talks, once", talk, { "p", "d", "h", "h", "r" }, "c+" },
        { "a key down before the call says nothing", talk, { "d", "h", "r" }, "" },
        { "a plain call in its place isn't answered", talk, { "p", other, "d", "h", "r" }, "" },
        { "nor another to talk over", talk, { "p", self:call("d", true), "d", "h", "r" }, "" },
        { "a key that was forgotten says nothing", talk, { "p", "x", "h", "r" }, "" },
    }) do
        local said = self:play(case[2], case[3])
        self:check(said == case[4], "%s (\"%s\" for \"%s\")", case[1], said, case[4])
    end
    PlayerCalls.current = nil
    Log.Info("AnswerKeyTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return AnswerKeyTest
