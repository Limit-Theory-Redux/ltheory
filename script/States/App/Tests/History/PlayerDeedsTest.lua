-- Checks what the history keeps of the player's deeds (doc/script/history.md, The player's deeds), without a scene:
-- - ships lost near the player are one fight until a pause, and it is told only once they took part in it;
-- - a fight from `playerShips` on is a legend by its kind (over a realm, a crime, over raiders), grows while it
--   goes on, and a smaller one is none;
-- - the strongest deed of an evening in a system keeps the name, a later evening gives another, and the galaxy keeps
--   no more than `mostNames`;
-- - every deed has a line in the chronicle and a story in the news, whole and without gaps;
-- - legends of the player's from an older save, which have no weight, count by their losses.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr History/PlayerDeedsTest
local Application = require("States.Application")
local History = require("Shared.History")
local LiveDeeds = require("Shared.History.LiveDeeds")
local PlayerFights = require("Shared.History.PlayerFights")
local Sheets = require("Shared.News.Sheets")
local Live = require("Shared.News.Desks.Live")

local Legends = History.Legends
local WHO = "Tamsin Orrel"
local GAP, REACH = 600, 100

---@class PlayerDeedsTest: Application
local PlayerDeedsTest = Subclass("PlayerDeedsTest", Application)

function PlayerDeedsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("PlayerDeedsTest: FAILED: " .. what, ...)
    end
    return ok
end

local function lose(state, key, count, now, byPlayer, system)
    local over
    for _ = 1, count do
        over = PlayerFights.lost(state, system or 1, { key = key, byPlayer = byPlayer, x = 5, y = 0, z = 0 }, now, GAP,
            REACH) or over
    end
    return over
end

function PlayerDeedsTest:fights()
    local state = PlayerFights.state()
    lose(state, 1, 3, 0)
    self:check(PlayerFights.telling(state.fight) == nil, "a fight the player only watched is not told")
    PlayerFights.struck(state, 1, 10, GAP)
    lose(state, "raiders", 2, 20, true)
    local told = PlayerFights.telling(state.fight)
    self:check(told and told.lost == 5 and told.kills == 2 and #told.sides == 2 and told.at[1] == 5,
        "one they struck in is, with every side's losses")
    self:check(PlayerFights.telling(state.fight) == nil, "and not twice while nothing more is lost")
    local over = lose(state, 1, 1, 20 + GAP + 1)
    self:check(over ~= nil and state.fight.id == 2 and state.fight.lost == 1, "after a pause it is another fight")
end

---A fight's deed of the player's.
local function deedOf(id, sides, fields)
    local deed = { kind = "fight", id = id, system = 1, sides = {}, lost = 0, kills = 0, at = { 1, 2, 3 } }
    for key, lost in pairs(sides) do
        deed.sides[#deed.sides + 1] = { key = key, lost = lost }
        deed.lost = deed.lost + lost
    end
    for k, v in pairs(fields or {}) do deed[k] = v end
    return deed
end

function PlayerDeedsTest:legends(model)
    local least, evening = Legends.setting("playerShips"), Legends.setting("eveningS")
    local function write(deed, played)
        LiveDeeds.write(model, { deed }, WHO, played)
        return LiveDeeds.named(model)
    end
    self:check(#write(deedOf(1, { [1] = least - 1 }), 0) == 0, "a skirmish has no name")
    local named = write(deedOf(1, { [1] = least, own = 1 }), 0)
    local first = named[1]
    if not self:check(#named == 1 and first.name, "a fight that costs enough has one") then return end
    self:check(first.name:find("Tamsin Orrel", 1, true) or first.name:find("1", 1, true) or #first.name > 3,
        "it reads as one (%s)", first.name)
    self:check(first.own == 1 and first.lost[1] == least and first.at[1] == 1, "it knows the player's own losses")
    write(deedOf(1, { [1] = least + 4, own = 1 }), 60)
    self:check(#LiveDeeds.named(model) == 1 and first.lost[1] == least + 4 and first.weight == least + 5,
        "it grows while it goes on")
    local event = model.events[first.event]
    self:check(event.magnitude == least + 5 and event.legend == first.id, "with its line in the chronicle")
    -- The same evening: weaker gives none, stronger takes its place.
    LiveDeeds.write(model, { { kind = "relief", system = 1, realm = 1, site = "Dock", good = "steel" } }, WHO, 100)
    self:check(#LiveDeeds.named(model) == 1 and first.notable, "a smaller deed of the evening has no name")
    named = write(deedOf(2, { raiders = least + 20 }, { kills = 1 }), 200)
    self:check(#named == 1 and named[1] ~= first and not event.legend, "a greater one takes the name")
    self:check(named[1].outcome == Legends.Outcome.Defence, "a fight with raiders is a defence")
    named = write(deedOf(3, { [1] = least }, { crime = true }), 200 + evening + 1)
    self:check(#named == 2 and named[2].outcome == Legends.Outcome.Crime, "the next evening has its own, here a crime")
    -- What tells it.
    local Teller = History.LegendTeller
    for _, legend in ipairs(named) do
        local text = Teller.line(model, legend) .. table.concat(Teller.site(model, legend), "\n")
            .. (Teller.captain(model, legend, 1, 1) or "")
        self:check(not text:find("[{}]") and text:find(WHO, 1, true), "its telling is whole (%s)", text)
    end
    -- The galaxy keeps so many.
    local most = Legends.setting("mostNames")
    for i = 1, most + 5 do
        LiveDeeds.write(model, { { kind = "saved", system = 2, realm = 1, site = "Dock " .. i } }, WHO,
            evening * (i + 3))
    end
    self:check(#LiveDeeds.named(model) == most, "no more than %d names (%d)", most, #LiveDeeds.named(model))
    -- One from before deeds were weighed.
    named = LiveDeeds.named(model)
    named[#named].weight, named[#named].played = nil, nil
    LiveDeeds.write(model, { deedOf(9, { [1] = least + 50 }) }, WHO, evening * 200)
    self:check(#LiveDeeds.named(model) == most and not named[#named].notable, "an older one goes by its losses")
end

function PlayerDeedsTest:told(model)
    local from, clock = #model.events, 1e9
    local deeds = { { kind = "built", system = 3, realm = 1, site = "Orrel Yard" } }
    for _, kind in ipairs({ "saved", "relief", "trail" }) do
        deeds[#deeds + 1] = { kind = kind, system = 3, realm = 1, site = "The Dock", good = "steel" }
    end
    LiveDeeds.write(model, deeds, WHO, clock)
    self:check(#model.events == from + 4, "each deed is a line of the chronicle")
    for id = from + 1, #model.events do
        local event = model.events[id]
        local line = History.Narrator.line(model, event)
        self:check(line:find(WHO, 1, true) and not line:find("[{}]") and not line:find("nil"), "that reads (%s)", line)
        local sheet, angles = Sheets.event(model, event, {}, model.year), 0
        for _, angle in ipairs(Live[event.kind].angles) do
            if angle.when(sheet) then angles = angles + 1 end
        end
        self:check(angles > 0, "the news has a story for %s", event.outcome)
        local clauses = Live[event.kind].details(sheet, { pick = function(_, _, list) return list[1] end })
        self:check(type(clauses) == "table" and (not event.legend or clauses[#clauses].x.N ~= nil),
            "with what the place is called since")
    end
end

function PlayerDeedsTest:onInit()
    self.passed, self.failed = 0, 0
    local model = History.runOnGalaxy(nil, 7, 300, { systems = 12, legends = true })
    self:fights()
    self:legends(model)
    self:told(model)
    Log.Info("PlayerDeedsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return PlayerDeedsTest
