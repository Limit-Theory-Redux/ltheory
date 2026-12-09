-- Checks the history's names (`Shared/History/NameCulture`): over a large batch of cultures and
-- names from fixed seeds, no generated word is a common English word, a seed gives the same words
-- every time, and a sample of words that never were English is what those seeds gave before words
-- were checked (a rejected word is drawn again from an RNG of its own, so the culture's RNG gives
-- every later word as it did). Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr History/NameCultureTest
local Application = require("States.Application")
local NameCulture = require("Shared.History.NameCulture")

---@class HistoryNameCultureTest: Application
local NameCultureTest = Subclass("HistoryNameCultureTest", Application)

local SEEDS = 200

-- Words of the batch, by position, as the seeds gave them before words were checked.
local SAMPLE = {
    [1] = "Reicith", [1001] = "Vrophon", [2001] = "Zaerushern", [3001] = "Quawurn", [4001] = "Vrausteir",
    [5001] = "Xouxycous", [6001] = "Meshaegrest", [7001] = "Ligivun", [8001] = "Giyilio", [9001] = "Widiam",
    [10001] = "Thoriok", [11001] = "Staiphaidrail", [12001] = "Yialyrn", [13001] = "Raeraestiax",
    [14001] = "Yiabraibrys", [15001] = "Chaediatau", [16001] = "Thouthouthour", [17001] = "Grehauvrex",
    [18001] = "Zhonain", [19001] = "Khosun", [20001] = "Trizher", [21001] = "Lailaim", [22001] = "Ziodrau",
    [23001] = "Pheitruchush", [24001] = "Douphoutren", [25001] = "Voufoveind", [26001] = "Kexern",
    [27001] = "Kiabith", [28001] = "Houhiam", [29001] = "Grioreis", [30000] = "Gaegaen",
}

---Every generated word, in order: per seed a culture and two drifted from it, each naming places,
---factions and people from the seed's RNG.
local function generate()
    local words = {}
    for seed = 1, SEEDS do
        local rng = RNG.Create(seed)
        local root = NameCulture(rng)
        for _, culture in ipairs({ root, NameCulture(rng, root), NameCulture(rng, root) }) do
            for _ = 1, 20 do words[#words + 1] = culture:placeName(rng) end
            for _ = 1, 10 do words[#words + 1] = culture:factionName(rng):match("^the (%a+) ") end
            for _ = 1, 10 do
                local given, family = culture:personName(rng)
                words[#words + 1] = given
                words[#words + 1] = family
            end
        end
    end
    return words
end

function NameCultureTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("HistoryNameCultureTest: %s failed", what)
    end
end

function NameCultureTest:onInit()
    self.passed, self.failed = 0, 0
    local words = generate()
    self:check(#words == 30000, "the batch has 30000 words")

    local english = {}
    for _, word in ipairs(words) do
        if NameCulture.isEnglish(word) then english[#english + 1] = word end
    end
    self:check(#english == 0, string.format("no word is English (found: %s)", table.concat(english, ", ")))
    self:check(NameCulture.isEnglish("With") and NameCulture.isEnglish("the"), "common words are English")

    local again = generate()
    local same = true
    for i, word in ipairs(words) do same = same and again[i] == word end
    self:check(same, "the same seeds give the same words")

    for i = 1, #words do
        if SAMPLE[i] then
            self:check(words[i] == SAMPLE[i], string.format("word %d is %s (got %s)", i, SAMPLE[i], words[i]))
        end
    end

    Log.Info("HistoryNameCultureTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return NameCultureTest
