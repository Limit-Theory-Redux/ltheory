-- Checks the player's own story (`Shared/Story`) without a game, on a history of its own that plays on for some years:
-- the recording's changes lead from today's map back to the one it began with (`map`); the film shows every step in
-- order, ends on today's map and keeps its length (`film`); small things of a kind become one entry, big ones never do,
-- and the list keeps its limit (`entries`); every kind of entry has whole sentences (`words`); and a save gives all
-- of it back (`saved`).
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr News/StoryTest
local Application = require("States.Application")
local History = require("Shared.History")
local PlayRecorder = require("Shared.Story.PlayRecorder")
local StoryDefs = require("Shared.Definitions.StoryDefs")
local StoryFilm = require("Shared.Story.StoryFilm")
local StoryList = require("Shared.Story.StoryList")
local StoryWords = require("Shared.Story.StoryWords")
local SaveFile = require("SaveFile")

---@class StoryTest: Application
local StoryTest = Subclass("StoryTest", Application)

local SEED, YEARS, SYSTEMS = 5, 1900, 185
local PLAYED_YEARS, YEAR_S = 40, 1200

function StoryTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        if self.failed <= 20 then Log.Warn("StoryTest: FAILED: " .. what, ...) end
    end
    return ok
end

---Whether two maps are the same: holders, stations and wars.
local function sameMap(a, b)
    for i = 1, math.max(#a.owners, #b.owners) do
        if a.owners[i] ~= b.owners[i] or a.stations[i] ~= b.stations[i] then return false end
    end
    for key in pairs(a.wars) do if not b.wars[key] then return false end end
    for key in pairs(b.wars) do if not a.wars[key] then return false end end
    return a.here == b.here
end

local function mapOf(model, here)
    local owners, stations, wars = PlayRecorder.now(model, here)
    return { owners = owners, stations = stations, wars = wars, here = here }
end

---The history plays on while the player goes from system to system.
function StoryTest:map(model)
    local recorder, list, now, here = PlayRecorder(), StoryList(), 0, 1
    list:begin("Mira Voss", 0)
    self.began = mapOf(model, here)
    recorder:look(model, here, now)
    self:check(#recorder.changes == 0, "the first look finds %d changes", #recorder.changes)
    list:add("start", { place = here }, now)
    for year = 1, PLAYED_YEARS do
        now = now + YEAR_S
        model:run(1, 1)
        if year % 5 == 0 then
            here = model.systems[here].links[1] or here
            list:add("built", { place = here, name = "Outpost " .. year }, now)
        end
        recorder:look(model, here, now)
        local count = #recorder.changes
        recorder:look(model, here, now)
        self:check(#recorder.changes == count, "a second look finds more")
    end
    self:check(#recorder.changes > 0, "nothing changed in %d years", PLAYED_YEARS)
    self.recorder, self.list, self.now, self.here = recorder, list, now, here
    Log.Info("StoryTest: %d changes in %d years, %d bytes saved", #recorder.changes, PLAYED_YEARS,
        #SaveFile.encode(recorder:data()))
end

function StoryTest:film(model)
    local film = StoryFilm(model, self.recorder.changes, self.list.entries, self.here, self.now)
    self:check(sameMap(film, self.began), "the film does not begin with the first map")
    local limits = StoryDefs.Film
    self:check(film.seconds >= limits.least and film.seconds <= limits.most, "it takes %.1f s", film.seconds)
    local clock, step, frames = film:clock(), 0, 0
    while not film.done and frames < 10000 do
        film:update(1 / 30)
        frames = frames + 1
        self:check(film:clock() >= clock, "the clock goes back")
        self:check(film.step >= step, "a step comes twice")
        clock, step = film:clock(), film.step
    end
    self:check(film.done and step == #film.steps, "it ends after %d of %d steps", step, #film.steps)
    self:check(sameMap(film, mapOf(model, self.here)), "it does not end with today's map")
    self:check(#film.named <= limits.named, "%d names at once", #film.named)
    -- A long story: no longer film, and nothing left out.
    local many, told = StoryList(), 0
    many:begin("Mira Voss", 0)
    for i = 1, 400 do many:add("built", { place = 1, name = "Outpost " .. i }, i * 60) end
    film = StoryFilm(model, {}, many.entries, 1, 30000)
    for _, s in ipairs(film.steps) do told = told + #s.entries end
    self:check(told == 400 and film.seconds <= limits.most, "%d of 400 in %.1f s", told, film.seconds)
    self:check(StoryFilm(model, {}, {}, 1, 100).done, "a film of nothing has no end")
end

function StoryTest:entries()
    local list = StoryList()
    self:check(list:add("start", {}, 0) == nil, "there is an entry before the first life")
    list:begin("Mira Voss", 0)
    local one = list:add("kills", { place = 1, what = "raiders" }, 10)
    list:add("kills", { place = 1, what = "raiders" }, 20)
    local more = list:add("kills", { place = 1, what = "raiders" }, 30)
    self:check(one.first and one.n == 1 and more.n == 2 and #list.entries == 2, "the first kill is one of many")
    list:add("kills", { place = 2, what = "raiders" }, 40)
    self:check(#list.entries == 3, "kills at two places are one entry")
    local fight = list:add("fight", { place = 1, lost = 2 }, 50)
    local big = list:add("fight", { place = 1, lost = 9, big = true }, 60)
    local small = list:add("fight", { place = 1, lost = 2 }, 70)
    self:check(fight ~= big and big.n == 1 and small ~= big, "a large fight is joined")
    self:check(list:add("fight", { place = 1, lost = 1 }, 80) == small and small.lost == 3, "small fights are not joined")
    self:check(list:add("fight", { place = 1, lost = 1 }, 80 + 2 * StoryDefs.Kinds.fight.joinS) ~= small,
        "fights of two days are joined")
    list:finish(200000)
    list:begin("Sera Voss", 200000)
    local after = list:add("kills", { place = 1, what = "raiders" }, 200010)
    self:check(after ~= more and after.life == 2, "the next life goes on with the first one's entry")
    -- The limit: small ones make room, big ones stay, no kill is lost while there is one like it.
    local kills = 0
    for i = 1, StoryDefs.Entries * 3 do
        local now = 200010 + i * 60
        if i % 10 == 0 then list:add("built", { place = 1, name = "Outpost " .. i }, now)
        else
            list:add("kills", { place = i, what = "raiders" }, now)
            kills = kills + 1
        end
        self:check(#list.entries <= StoryDefs.Entries, "%d entries", #list.entries)
    end
    local built, last, counted = 0, 0, 0
    for _, e in ipairs(list.entries) do
        if e.kind == "built" then built = built + 1 end
        if e.kind == "kills" and e.life == 2 then counted = counted + e.n end
        self:check(e.at >= last, "an entry of %d stands after one of %d", e.at, last)
        last = e.at
    end
    self:check(built == StoryDefs.Entries * 3 / 10, "%d stations are left", built)
    self:check(counted == kills + 1, "%d of %d kills are left", counted, kills + 1)
end

function StoryTest:words(model)
    local place, realm = 1, 1
    local cases = {
        { "start" }, { "since" }, { "died", name = "Mira Voss", what = "killed", by = "raiders" },
        { "died", name = "Mira Voss", what = "star" }, { "died", name = "Mira Voss", what = "unknown" },
        { "wentOn", what = "captain", name = "Sera Voss", who = "Mira Voss" }, { "wentOn", what = "free", name = "Sera Voss" },
        { "wentOn", what = "newcomer", name = "Sera Voss" }, { "ship", what = "Hauler", name = "Hauler 8" },
        { "shipLost", name = "Hauler 8", who = "Orvu Vask", died = true, by = "raiders" },
        { "shipLost", name = "Hauler 8", who = "Orvu Vask" }, { "shipLost", name = "Hauler 8" },
        { "captured", name = "Red Lantern", realm = realm }, { "built", name = "Outpost 2", first = true },
        { "grown", name = "Outpost 2" }, { "grown", name = "Outpost 2", n = 3 },
        { "stationLost", name = "Outpost 2", by = "raiders" }, { "stationKill", name = "Outpost 2", realm = realm },
        { "kills", what = "raiders" }, { "kills", what = "raiders", n = 4 }, { "kills", what = "realm", realm = realm, n = 2 },
        { "kills", what = "free" }, { "fight", by = "raiders", won = true, lost = 3 }, { "fight", won = false, lost = 1 },
        { "fight" }, { "fight", n = 3, lost = 4 }, { "rank", what = "Pilot", realm = realm },
        { "rank", what = "WingLeader", realm = realm }, { "rank", what = "Admiral", realm = realm },
        { "rank", what = "Pilot", realm = realm, down = true }, { "rank", what = "left", realm = realm },
        { "faction", what = "founded", name = "Voss Company" }, { "faction", what = "sworn", realm = realm },
        { "faction", what = "free", name = "the Varn League" }, { "find", what = "laser", name = "Halden Rockbiter" },
        { "find", what = "legend", name = "the Gate of Ash" }, { "find", what = "signal", name = "Hidden cache" },
        { "find", what = "signal", name = "Cradle of the Varn" }, { "find", what = "signal" }, { "mapped" }, { "mapped", n = 7 },
    }
    for _, job in ipairs({ "haul", "guard", "bounty", "scout", "recover", "rescue", "photo", "order" }) do
        cases[#cases + 1] = { "job", what = job, first = true }
        cases[#cases + 1] = { "job", what = job }
        cases[#cases + 1] = { "job", what = job, n = 3 }
    end
    local seen = {}
    for _, case in ipairs(cases) do
        case.kind, case.at, case.n, case.life = case[1], 100, case.n or 1, 1
        seen[case.kind] = true
        for _, at in ipairs({ place, false }) do
            case.place = at or nil
            local text = StoryWords.of(case, model)
            local all = text.head .. "|" .. text.meta .. "|" .. text.label
            self:check(not all:find("nil") and not all:find("%%") and not all:find("  ") and not all:find("[,|]%s*,"),
                "%s reads: %s", case.kind, all)
            if at then Log.Info("StoryTest: %s | %s", text.head, text.meta) end
        end
    end
    for kind in pairs(StoryDefs.Kinds) do self:check(seen[kind], "%s was not read", kind) end
    self:check(StoryWords.span({ from = 0, till = 40000 }) == "0 MIN TO 11 H", "a life reads %s",
        StoryWords.span({ from = 0, till = 40000 }))
end

function StoryTest:saved(model)
    local data = SaveFile.decode(SaveFile.encode({ list = self.list:data(), map = self.recorder:data() }))
    local list, recorder = StoryList(), PlayRecorder()
    list:load(data.list)
    recorder:load(data.map)
    self:check(#list.entries == #self.list.entries and #list.lives == #self.list.lives, "entries are lost")
    self:check(list:knows("built") and not list:knows("captured"), "what was done before is forgotten")
    local film = StoryFilm(model, recorder.changes, list.entries, self.here, self.now)
    self:check(sameMap(film, self.began), "the film of a loaded game begins elsewhere")
    recorder:look(model, self.here, self.now)
    self:check(#recorder.changes == #self.recorder.changes, "loading is a change")
    -- Nothing usable in it.
    list:load({ lives = 3, entries = { 1, { kind = "nothing" } }, seen = "x" })
    recorder:load({ changes = { 1, { 1, 2 } } })
    self:check(#list.entries == 0 and #recorder.changes == 0, "a broken save is taken in")
end

function StoryTest:onInit()
    self.passed, self.failed = 0, 0
    local model = History.runOnGalaxy(nil, SEED, YEARS, { systems = SYSTEMS })
    for _, part in ipairs({ "map", "film", "entries", "words", "saved" }) do
        local ok, err = xpcall(function() self[part](self, model) end, debug.traceback)
        self:check(ok, "%s ran (%s)", part, tostring(err))
    end
    Log.Info("StoryTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return StoryTest
