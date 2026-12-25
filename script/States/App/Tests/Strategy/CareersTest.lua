-- Leaders, officers and careers (`Careers`, `CivStrategyProcess`): who gets a post, what a goal's end does to the one
-- who had charge of it, and that the factions of a small galaxy's history go by it. Logs each failed check and ends
-- with a failure exit code.
--
--   ltr Strategy/CareersTest
--
-- Design: doc/script/careers.md

local Application = require('States.Application')
local History     = require('Shared.History')
local Careers     = require('Shared.History.Careers')

---@class CareersTest: Application
local CareersTest = Subclass("CareersTest", Application)

local SYSTEMS, YEARS, LOOKS = 100, 150, 60

---@param ok boolean
---@param what string
function CareersTest:check(ok, what)
    self.passed, self.failed = (self.passed or 0) + (ok and 1 or 0), (self.failed or 0) + (ok and 0 or 1)
    if ok then Log.Info("CareersTest: ok - %s", what) else Log.Warn("CareersTest: FAILED - %s", what) end
end

function CareersTest:careers()
    local people = { novice = {}, veteran = { experience = { war = 30 } }, trader = { experience = { trade = 30 } } }
    local ids = { "novice", "trader", "veteran" }
    local function recordOf(id) return people[id] end
    self:check(Careers.pick(ids, "Admiral", nil, recordOf) == "veteran", "the one who fought most becomes admiral")
    self:check(Careers.pick(ids, "Governor", nil, recordOf) == "trader", "the one who traded most becomes governor")
    local trust = Careers.settle(nil, "reached")
    self:check(trust > Careers.START_TRUST, "a goal reached raises the trust in them")
    for _ = 1, 4 do trust = Careers.settle(trust, "failed") end
    self:check(Careers.relieved(trust, nil), "one who fails again and again is relieved")
    self:check(not Careers.relieved(nil, nil), "a new one is not")
    self:check(Careers.edge({ war = 30 }, 0.25) > Careers.edge({ war = 5 }, 0.25), "experience tells in battle")
end

---Looks at every faction of a history once a year.
function CareersTest:history()
    local model = History.runOnGalaxy(nil, 3, YEARS, { systems = SYSTEMS, annals = false })
    local goals, led, sent, twice, seats, held, most = 0, 0, 0, 0, 0, 0, 0
    for _ = 1, LOOKS do
        model:run(1, 1)
        for _, faction in ipairs(model.factions) do
            local plan = faction.alive and faction.plan
            local busy = {}
            for _, goal in ipairs(plan and plan.goals or {}) do
                goals = goals + 1
                local officer = goal.officer and model.figures[goal.officer]
                if officer and officer.faction == faction.id then led = led + 1 end
                if officer and busy[officer.id] then twice = twice + 1 end
                if officer then busy[officer.id] = true end
                local h = model:holding(model.systems[goal.system], faction.id)
                if h and h.fleet > 0 then sent = sent + 1 end
            end
            most = math.max(most, plan and #plan.goals or 0, faction.officers and #faction.officers - 3 or 0)
            if faction.alive and faction.seat then
                seats = seats + 1
                if model:holding(model.systems[faction.seat], faction.id) then held = held + 1 end
            end
        end
    end
    self:check(goals > 0, string.format("leaders at war set goals (%d seen)", goals))
    -- (One who has just become the leader is followed at the next step.)
    self:check(led >= goals * 0.95 and twice == 0,
        string.format("each has an officer of its own (%d, %d twice)", led, twice))
    self:check(sent >= goals * 0.8, string.format("and ships there (%d of %d)", sent, goals))
    self:check(most <= 2, "no faction has more goals or officers than it may")
    self:check(seats > 0 and held >= seats * 0.95,
        string.format("leaders live in what they hold (%d of %d)", held, seats))
end

---What happens in the live game reaches the leaders: losses there make them think again before their year is up.
function CareersTest:news()
    local model = History.runOnGalaxy(nil, 3, YEARS, { systems = SYSTEMS, annals = false })
    local strategy, told = model:process("strategy"), {}
    -- The leaders thought at different times: a short step in, those whose year is not up. They are at peace and
    -- have no goal, since a war that begins and a goal that ends make a leader think again as well.
    model:run(0.01, 0.01)
    for _, faction in ipairs(model.factions) do
        local plan = faction.alive and faction.wars == 0 and faction.plan
        if plan and #plan.goals == 0 and plan.thinkAt > model.year + 0.1 then
            told[#told + 1] = { faction = faction, thinkAt = plan.thinkAt }
            strategy:news(model, faction.id, 0, nil, 1)
        end
    end
    model:run(0.01, 0.01)
    local quiet, again = {}, 0
    for _, t in ipairs(told) do
        if t.faction.alive and t.faction.wars == 0 then
            quiet[#quiet + 1] = t.faction
            if t.faction.plan.thinkAt ~= t.thinkAt then again = again + 1 end
        end
    end
    self:check(#quiet >= 2 and again == 0,
        string.format("one ship lost does not make a leader think again (%d of %d did)", again, #quiet))
    local a, b = quiet[1], quiet[2]
    if not b then return end
    local before, other = a.plan.thinkAt, b.plan.news
    strategy:news(model, a.id, 0, nil, 0, 1)
    self:check(b.plan.news == other, "nobody hears of it whom it does not concern")
    model:run(0.01, 0.01)
    self:check(a.plan.thinkAt > before and a.plan.news == 0, "a station lost does")
end

function CareersTest:onInit()
    Application.onInit(self)
    self:careers()
    self:history()
    self:news()
    Log.Info("CareersTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return CareersTest
