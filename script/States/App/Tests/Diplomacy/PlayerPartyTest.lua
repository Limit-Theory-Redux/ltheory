-- Checks the player's faction in the history (`Shared/Diplomacy/PlayerParty`), without a scene: it is founded once and
-- keeps its id; its station makes it govern an empty system and a neighbour of whom it borders; no process decides for
-- it over a hundred years, while the others go on; its realm is weighed as any other; a next person leads it; one who
-- inherits nothing ends it; and the player alone is a party too.
-- Logs each failed check and ends with a failure exit code. Design: doc/script/diplomacy.md
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Diplomacy/PlayerPartyTest
local Application = require("States.Application")
local History = require("Shared.History")
local PlayerParty = require("Shared.Diplomacy.PlayerParty")
local RealmFacts = require("Shared.Diplomacy.RealmFacts")
local Standing = require("Shared.Diplomacy.Standing")

---@class PlayerPartyTest: Application
local PlayerPartyTest = Subclass("PlayerPartyTest", Application)

function PlayerPartyTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("PlayerPartyTest: FAILED: " .. what, ...)
    end
    return ok
end

---An empty system next to a held one.
local function edge(model)
    for _, s in ipairs(model.systems) do
        for _, id in ipairs(not s.owner and #s.holdings == 0 and s.links or {}) do
            if model.systems[id].owner then return s, model.systems[id].owner end
        end
    end
end

function PlayerPartyTest:onInit()
    self.passed, self.failed = 0, 0
    local model = History.runOnGalaxy(nil, 4, 250, { systems = 60, legends = false, model = { settleDifficulty = 3 } })
    local s, neighbour = edge(model)
    if not self:check(s, "there is an empty system beside a realm") then return self:quit(Core.ExitCode.Failure) end
    local alone = PlayerParty.update(model, { given = "Mira", family = "Voss", fleet = 2, treasury = 500,
        stations = {} })
    self:check(Standing.playerId(model) == Standing.ALONE and alone.fleet == 2, "the player alone is a party")
    self:check(#Standing.reasons(model, neighbour, Standing.ALONE) == 0, "nobody thinks anything of a stranger")
    local facts = { name = "the Free Company", given = "Mira", family = "Voss", born = model.year - 30, fleet = 6,
        treasury = 90000, stations = { [s.id] = 2 }, makes = { 2 } }
    local faction = PlayerParty.update(model, facts)
    local id = faction.id
    local ruler = model.figures[faction.ruler]
    self:check(Standing.playerId(model) == id and ruler.given == "Mira", "their faction is in it")
    self:check(PlayerParty.update(model, facts).id == id, "it is founded once")
    model:run(1, 1)
    self:check(s.owner == id, "its stations govern the empty system")
    self:check(Standing.adjoin(model, id, neighbour), "it borders its neighbour")
    local alive = model:territory()
    local listed = false
    for _, f in ipairs(alive) do listed = listed or f.id == id end
    self:check(not listed, "no process has it in its list")
    local before = { ruler = faction.ruler, era = faction.era, liege = faction.liege }
    for _ = 1, 100 do
        PlayerParty.update(model, facts)
        model:run(1, 1)
    end
    self:check(faction.alive and faction.ruler == before.ruler and faction.era == before.era and faction.liege == nil,
        "nothing was decided for it in a hundred years")
    local systems = 0
    for _, other in ipairs(model.systems) do
        local h = model:holding(other, id)
        if h and h.stations > 0 then systems = systems + 1 end
    end
    self:check(systems == 1, "it settled nothing by itself (%d)", systems)
    self:check(Standing.power(model, id) > 2, "it is weighed (%.1f)", Standing.power(model, id))
    local lines, seen = RealmFacts.list(model, s.id), false
    for _, line in ipairs(lines) do seen = seen or line.id == id end
    self:check(#lines > 0 and not seen, "the list has the others")
    -- A feud of the running game, and its end.
    facts.hostile = { [neighbour] = true }
    PlayerParty.update(model, facts)
    self:check(Standing.mood(model, neighbour, id) == "war" and PlayerParty.fights(model, neighbour),
        "a fight is known")
    facts.hostile = { [neighbour] = false }
    PlayerParty.update(model, facts)
    self:check(not PlayerParty.fights(model, neighbour), "and its end")
    -- Someone else leads it.
    facts.given, facts.family, facts.born = "Oren", "Voss", model.year - 40
    PlayerParty.update(model, facts)
    self:check(model.figures[faction.ruler].given == "Oren" and model.figures[before.ruler].died, "an heir leads it")
    facts.name, facts.stations = nil, {}
    PlayerParty.update(model, facts)
    self:check(not faction.alive and Standing.playerId(model) == Standing.ALONE, "nothing handed on ends it")
    model:run(5, 1)
    Log.Info("PlayerPartyTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return PlayerPartyTest
