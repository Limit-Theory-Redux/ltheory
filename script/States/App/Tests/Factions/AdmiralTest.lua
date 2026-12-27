-- Admirals: what they decide from what they know (`AdmiralPlan`), and which part of a fleet does it
-- (`AdmiralSystem:groupsOf`), without a game. The orders they give and the way out through the gate are
-- checked in a game by `Testbeds/WarFront`, peace by `Testbeds/HomeFleetPatrol`. Logs each failed check and
-- ends with a failure exit code.
--
--   ltr Factions/AdmiralTest
--
-- Design: doc/script/factions.md ("Admirals")

local Application   = require('States.Application')
local Entity        = require('Core.ECS.Entity')
local Factions      = require('Modules.Factions.Components')
local AdmiralSystem = require('Modules.Factions.Systems.AdmiralSystem')
local AdmiralPlan   = require('Shared.Strategy.AdmiralPlan')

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

---A fleet of two battle groups and three ships of none: its wings, and what each group does.
function AdmiralTest:checkGroups()
    local ships, order, leader = {}, {}, Entity.Create("Leader")
    -- (Group, worth), as they came.
    for i, of in ipairs({ { 1, 1 }, { 2, 3 }, { nil, 1 }, { 1, 9 }, { nil, 1 }, { 2, 1 }, { nil, 1 }, { 1, 3 } }) do
        local ship = Entity.Create("Ship " .. i)
        if of[1] then ship:add(Factions.HomeFleet(of[1], "Fighter")) end
        order[i], ships[ship.id] = ship.id, of[2]
    end
    local command = { leader = leader, order = order, admiral = { ships = ships, plan = "anchor" } }
    local commands = AdmiralSystem.commands
    AdmiralSystem.commands = { command }
    local groups = AdmiralSystem:groupsOf({ leader = leader })
    self:check(#groups == 2 and #groups[1].ids == 3 and #groups[2].ids == 2, "each battle group is a wing of its own")
    self:check(groups[1].ids[1] == order[4] and groups[2].ids[1] == order[2], "its largest ship leads it")
    self:check(groups[1].work == "anchor" and groups[2].work == "anchor", "both lie at anchor")
    command.admiral.plan = "patrol"
    groups = AdmiralSystem:groupsOf({ leader = leader })
    self:check(groups[1].work == "anchor" and groups[2].work == "patrol", "one of them stays when the other patrols")
    command.admiral.plan = "defend"
    groups = AdmiralSystem:groupsOf({ leader = leader })
    self:check(groups[1].work == "battle" and groups[2].work == "battle", "an enemy is the business of both")
    AdmiralSystem.commands = commands
end

function AdmiralTest:onInit()
    Application.onInit(self)
    self:checkGroups()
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

    -- A station of a faction sworn to theirs.
    local function sworn(enemy)
        local post = place(8, 100, enemy, Config.game.admirals.swornValue)
        post.sworn = true
        return post
    end
    self:check(decide({ posts = { sworn(0) } }).plan == "withdraw", "a sworn faction's station alone is no home")
    d = decide({ posts = { place(5, 100, 0), sworn(80) } })
    self:check(d.plan == "defend" and d.targetId == 8, "threatened, it is defended")
    d = decide({ posts = { place(5, 100, 80), sworn(80) } })
    self:check(d.targetId == 5, "after one of their own")
    d = decide({ fight = { own = 60, enemy = 280 }, posts = { sworn(280) } })
    self:check(d.plan == "withdraw", "and nobody stands longer for it")

    -- With battle groups at home here.
    local cfg = Config.game.admirals
    local function base(sinceS, there, stops)
        return { id = 9, stops = stops or { 11, 12, 9 }, there = there or false, sinceS = sinceS }
    end
    local home = place(5, 100, 0)
    d = decide({ posts = { home }, base = base(0) })
    self:check(d.plan == "anchor" and d.targetId == 9, "one with a base here lies at anchor there")
    d = decide({ base = base(0), fight = lost, targets = { strong } })
    self:check(d.plan ~= "withdraw", "and never withdraws from it")
    d = decide({ posts = { home }, base = base(cfg.anchorS), plan = "anchor" })
    self:check(d.plan == "patrol" and d.targetId == 11, "after a while a group goes on patrol")
    local early = base(cfg.anchorS * 0.7)
    self:check(decide({ base = early, plan = "anchor", boldness = 1 }).plan == "patrol"
        and decide({ base = early, plan = "anchor" }).plan == "anchor", "a bold one sends it sooner")
    local on = { base = base(cfg.lookS * 3, false), plan = "patrol", targetId = 11 }
    self:check(decide(on).targetId == 11, "it flies to its first stop")
    on.base = base(cfg.lookS * 0.5, true)
    self:check(decide(on).targetId == 11, "has a look round there")
    on.base = base(cfg.lookS, true)
    self:check(decide(on).targetId == 12, "and flies on to the next")
    on.targetId = 9
    self:check(decide(on).plan == "anchor", "after the last it is at its base again")
    on.targetId = 77
    self:check(decide(on).plan == "anchor", "one whose stop is gone goes home")
    self:check(decide({ base = base(1e5, false, {}), plan = "anchor" }).plan == "anchor", "with nowhere to go it stays")
    d = decide({ base = base(0), plan = "patrol", targetId = 11, posts = { place(5, 100, 80) } })
    self:check(d.plan == "defend" and d.targetId == 5, "a threatened station ends the patrol")
    d = decide({ base = base(0), plan = "anchor", targets = { weak } })
    self:check(d.plan == "attack", "and an enemy here the peace")
    d = decide({ base = base(0), plan = "anchor", targets = { strong }, help = true })
    self:check(d.plan == "hold" and d.call, "too strong a one has them call their ships from next door")

    Log.Info("AdmiralTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return AdmiralTest
