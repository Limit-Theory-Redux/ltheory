-- Checks how things are named (`Shared/History/NameCulture`, doc/script/names.md), without a scene:
-- - over a large batch of peoples: no word is English, rude, a name of this world or hard to say, and each keeps its
--   length; a seed gives the same names every time, and different peoples seldom give the same one;
-- - a name takes one draw of the RNG it is made with, whatever it is;
-- - every form of a realm's name comes apart into its own name and its kind, and is known for a realm's;
-- - a galaxy's systems all have names of their own, and its worlds too;
-- - a game saved with the older tongues names things as it did, word for word.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr History/NameCultureTest
local Application = require("States.Application")
local BodyNames = require("Modules.CelestialObjects.BodyNames")
local NameWords = require("Config.Gen.Rulesets.Names.NameWords")
local Alike = require("Shared.Names.Alike")
local NameCulture = require("Shared.History.NameCulture")
local Unfit = require("Shared.Names.Unfit")

---@class HistoryNameCultureTest: Application
local NameCultureTest = Subclass("HistoryNameCultureTest", Application)

local SEEDS = 200

-- Words of the older tongues' batch, by position, as the seeds gave them.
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
---@param isOld boolean By the older tongues
local function generate(isOld)
    local words = {}
    for seed = 1, SEEDS do
        local rng = RNG.Create(seed)
        local root = NameCulture(rng, nil, isOld)
        for _, culture in ipairs({ root, NameCulture(rng, root), NameCulture(rng, root) }) do
            for _ = 1, 20 do words[#words + 1] = culture:placeName(rng) end
            for _ = 1, 10 do words[#words + 1] = (NameCulture.parts(culture:factionName(rng))) end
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

---The older tongues, which name what games saved with them still make.
function NameCultureTest:older()
    local words = generate(true)
    self:check(#words == 30000, "the older batch has 30000 words")
    for i in pairs(SAMPLE) do
        self:check(words[i] == SAMPLE[i], string.format("word %d is %s (got %s)", i, SAMPLE[i], words[i]))
    end
end

function NameCultureTest:words()
    local words, again = generate(false), generate(false)
    local bad, same, distinct, count = {}, true, {}, 0
    for i, word in ipairs(words) do
        same = same and again[i] == word
        if not distinct[word] then distinct[word], count = true, count + 1 end
        for part in word:lower():gmatch("%a+") do
            if Unfit.isEnglish(part) or Unfit.isKnown(part) or Unfit.isRude(part) or Unfit.isHard(part) or #part < 3
                or #part > 10 then
                bad[#bad + 1] = word
            end
        end
    end
    self:check(#words == 30000 and same, "the same seeds give the same words")
    self:check(#bad <= #words / 2000, string.format("hardly a word is unfit (%d: %s)", #bad,
        table.concat(bad, ", ", 1, math.min(#bad, 12))))
    self:check(count > #words * 0.7, string.format("most words are given once (%d of %d)", count, #words))
    self:check(NameCulture.isEnglish("With") and NameCulture.isEnglish("the"), "common words are English")
end

---Whatever is named, the RNG given moves on by one.
function NameCultureTest:draws()
    local makes = {
        culture = function(rng) return NameCulture(rng) end,
        place = function(rng, c) return c:placeName(rng) end,
        system = function(rng, c) return c:systemName(rng) end,
        station = function(rng, c) return c:stationName(rng) end,
        realm = function(rng, c) return c:factionName(rng) end,
        person = function(rng, c) return c:personName(rng) end,
        ship = function(rng, c) return c:shipName(rng, "Hauler", false) end,
        warship = function(rng, c) return c:shipName(rng, "Cruiser", true) end,
    }
    local culture = NameCulture(RNG.Create(5))
    for what, make in pairs(makes) do
        local a, b = RNG.Create(9), RNG.Create(9)
        make(a, culture)
        b:getInt(1, 2147483646)
        self:check(a:get31() == b:get31(), what .. " takes one draw")
    end
end

function NameCultureTest:realms()
    for name, want in pairs({
        ["the Varn Compact"] = { "Varn", "Compact" }, ["the Kingdom of Orsa"] = { "Orsa", "Kingdom" },
        ["High Duchy of Orsa"] = { "Orsa", "Duchy" }, ["the Varn-Olsen Combine"] = { "Varn-Olsen", "Combine" },
    }) do
        local stem, kind = NameCulture.parts(name)
        self:check(stem == want[1] and kind == want[2], name .. " comes apart: " .. stem .. ", " .. tostring(kind))
    end
    self:check(not NameCulture.isRealm("the end of Orsa") and not NameCulture.isRealm("the Varn"), "a text is no realm")
    local longest, known, kinds = "", true, {}
    for seed = 1, 3000 do
        local rng = RNG.Create(seed)
        local culture = NameCulture(rng)
        local name = culture:factionName(rng)
        local _, kind = NameCulture.parts(name)
        known = known and NameCulture.isRealm(name) and kind == culture.polity
        if not (NameCulture.isRealm(name) and kind == culture.polity) then Log.Warn("no realm's name: %s", name) end
        kinds[NameCulture.KindOfPolity[culture.polity]] = true
        if #name > #longest then longest = name end
    end
    self:check(known, "every realm's name is known for one, its kind its polity")
    self:check(#longest <= 34, "the longest is " .. longest)
    for _, kind in ipairs({ "DemocraticUnion", "Empire", "TribalUnion", "Kingdom", "Corporation", "TradingGuild" }) do
        self:check(kinds[kind], "some peoples make a state of the kind " .. kind)
    end
    local rng = RNG.Create(4)
    local culture = NameCulture(rng)
    local first = (NameCulture.parts(culture:factionName(RNG.Create(8))))
    local second = (NameCulture.parts(culture:factionName(RNG.Create(8), function(stem) return stem == first end)))
    self:check(first ~= second, "no two realms have one name: " .. first .. ", " .. second)
    self:check(NameCulture.paperOf("the Varn Compact") == NameCulture.paperOf("the Varn Compact"),
        "a paper keeps its name")
end

---Names easily taken for one another, and the nods to the game's origins among many ships.
function NameCultureTest:alike()
    for _, pair in ipairs({ { "Tegu", "Temu" }, { "Netha", "Etha" }, { "Ylethe", "Yletheini" }, { "Varn", "varn" } }) do
        self:check(Alike.names(pair[1], pair[2]) and Alike.names(pair[2], pair[1]), pair[1] .. " is like " .. pair[2])
    end
    for _, pair in ipairs({ { "Orsa", "Orsten" }, { "Varn", "Varenna" }, { "Miletham", "Milengi" } }) do
        self:check(not Alike.names(pair[1], pair[2]), pair[1] .. " is not like " .. pair[2])
    end
    local isNod, nods, count = {}, 0, 6000
    for _, name in ipairs(NameWords.nodship) do isNod[name] = true end
    for seed = 1, count / 20 do
        local rng = RNG.Create(seed)
        local culture = NameCulture(rng)
        for _ = 1, 20 do
            if isNod[culture:shipName(rng, "Hauler", false)] then nods = nods + 1 end
        end
    end
    self:check(nods > 0 and nods < count * 0.03, string.format("a nod is seldom (%d of %d ships)", nods, count))
    self:check(NameCulture.paperOf("the Varn Compact", true) == "The Varn Herald", "an older game's papers are Heralds")
end

function NameCultureTest:galaxy()
    local Generator = require("Shared.Galaxy.GalaxyGenerator")
    local Graph = require("Shared.Galaxy.GalaxyGraph")
    local graph = Generator.generate(require("Config.Gen.Rulesets").Galaxies.StandardGalaxy, 3)
    local used, twice, longest = {}, {}, ""
    local function use(name)
        if used[name] then twice[#twice + 1] = name end
        used[name] = true
        if #name > #longest then longest = name end
    end
    for _, c in ipairs(graph.clusters) do use(c.name) end
    local near = {}
    for _, c in ipairs(graph.clusters) do
        for i, a in ipairs(c.systems) do
            for k = i + 1, #c.systems do
                local one, other = graph.systems[a].name, graph.systems[c.systems[k]].name
                if Alike.names(one, other) then near[#near + 1] = one .. " and " .. other end
            end
        end
    end
    self:check(#near == 0, "no two neighbours are taken for one another: " .. table.concat(near, ", "))
    for _, s in ipairs(graph.systems) do
        use(s.name)
        for _, world in ipairs(s.worlds) do use(world) end
    end
    self:check(#twice == 0, "every place has a name of its own: " .. table.concat(twice, ", "))
    self:check(#longest <= 14, "none is long: " .. longest)
    local loaded = Graph.fromData(graph:toData())
    self:check(loaded.systems[2].worlds[1] == graph.systems[2].worlds[1], "a save keeps the names for worlds")

    local names, named = { "Arden", "Orsa" }, 0
    self:check(BodyNames.own("Bropo III", "Terran", names) == "Arden" and #names == 1, "a living world has a name")
    self:check(BodyNames.own("Bropo IV", "GasGiant", names) == "Bropo IV" and #names == 1, "a giant has its number")
    self:check(BodyNames.own("Bropo V", "Terran", nil) == "Bropo V", "and so has a world of an older game")
    for i = 1, 200 do
        if BodyNames.own("World " .. i, "Rocky", { "Arden" }) == "Arden" then named = named + 1 end
    end
    self:check(named > 30 and named < 90, "some rocky worlds have one: " .. named .. " of 200")
end

function NameCultureTest:onInit()
    self.passed, self.failed = 0, 0
    self:older()
    self:words()
    self:draws()
    self:realms()
    self:alike()
    self:galaxy()
    Log.Info("HistoryNameCultureTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return NameCultureTest
