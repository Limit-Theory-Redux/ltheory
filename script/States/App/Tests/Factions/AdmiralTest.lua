-- Admirals: what they decide from what they know (`AdmiralPlan`), without a game. The fleets they lead, the
-- orders they give and the way out through the gate are checked in a game by `Testbeds/WarFront`. Logs each
-- failed check and ends with a failure exit code.
--
--   ltr Factions/AdmiralTest
--
-- Design: doc/script/factions.md ("Admirals")

local Application  = require('States.Application')
local AdmiralPlan  = require('Shared.Strategy.AdmiralPlan')

---@class AdmiralTest: Application
local AdmiralTest = Subclass("AdmiralTest", Application)

---@param ok boolean
---@param what string
function AdmiralTest:check(ok, what)
    self.passed, self.failed = (self.passed or 0) + (ok and 1 or 0), (self.failed or 0) + (ok and 0 or 1)
    if ok then Log.Info("AdmiralTest: ok - %s", what) else Log.Warn("AdmiralTest: FAILED - %s", what) end
end

---A place to fight for.
local function place(id, own, enemy, value, distance)
    return { id = id, value = value or 1, own = own, enemy = enemy, distance = distance or 100e3 }
end

---What an admiral decides, in a situation of a plain one with a fleet of 100 and nothing going on.
---@param with table What is different
---@return AdmiralDecision
local function decide(with)
    local s = { posts = {}, targets = {}, help = false, home = true, boldness = 0, heldS = 0 }
    for k, v in pairs(with) do s[k] = v end
    return AdmiralPlan.decide(s, Config.game.admirals)
end

function AdmiralTest:onInit()
    Application.onInit(self)
    local weak, strong = place(1, 100, 60), place(2, 100, 140)

    local d = decide({ targets = { weak, strong } })
    self:check(d.plan == "attack" and d.targetId == 1, "they attack the station they can beat")
    d = decide({ targets = { place(1, 100, 60), place(3, 100, 60, 1.6) } })
    self:check(d.targetId == 3, "of two alike the more valuable")
    d = decide({ targets = { place(1, 100, 60, 1, 900e3), place(3, 100, 60, 1, 50e3) } })
    self:check(d.targetId == 3, "of two alike the nearer")

    d = decide({ targets = { strong } })
    self:check(d.plan == "hold" and not d.call, "against a stronger enemy they hold")
    d = decide({ targets = { strong }, help = true })
    self:check(d.plan == "hold" and d.call, "and call for help when there is any")

    local even = place(4, 100, 100)
    self:check(decide({ targets = { even } }).plan == "hold", "a careful mind asks for more than even odds")
    self:check(decide({ targets = { even }, boldness = 1 }).plan == "attack", "a bold one takes them")
    local close = place(4, 100, 88)
    self:check(decide({ targets = { close }, goal = "take" }).plan == "attack"
        and decide({ targets = { close }, goal = "hold" }).plan == "hold", "one sent to take a system asks for less")
    self:check(decide({ targets = { even }, heldS = 1e4 }).plan == "attack", "and so does one who has waited long")
    self:check(decide({ targets = { even }, plan = "attack", targetId = 4 }).plan == "attack",
        "an attack under way goes on at even odds")

    d = decide({ posts = { place(5, 100, 80), place(6, 100, 0, 2) }, targets = { weak } })
    self:check(d.plan == "defend" and d.targetId == 5, "a threatened station of their own comes first")
    d = decide({ posts = { place(5, 100, 180) }, help = true })
    self:check(d.plan == "defend" and d.call, "with help called to one they can hardly hold")

    local lost = { own = 40, enemy = 140 }
    d = decide({ fight = lost, targets = { strong } })
    self:check(d.plan == "withdraw", "a lost fight is broken off")
    d = decide({ fight = lost, targets = { strong }, home = false })
    self:check(d.plan ~= "withdraw", "not without a way home")
    d = decide({ fight = { own = 60, enemy = 140 }, posts = { place(5, 60, 140) } })
    self:check(d.plan == "defend", "at a station of their own they stand longer")

    self:check(decide({}).plan == "withdraw", "with nobody left to fight a visiting fleet goes home")
    self:check(decide({ posts = { place(5, 100, 0) } }).plan == "hold", "one at home stays by its station")

    Log.Info("AdmiralTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return AdmiralTest
