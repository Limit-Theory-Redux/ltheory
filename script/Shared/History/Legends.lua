local CivModel = require("Shared.History.CivModel")
local Annals = require("Shared.History.Annals")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")

-- Design: doc/script/history.md

---The legends of a history (`CivModel.legends`): what of its past is remembered by name. Made once, after
---the history ran, from its events and remnants; it changes neither and draws nothing from the model's own
---streams, so a history is the same with and without it. Plain data in, plain data out.
---
---Each war with a battle worth telling leaves a trail: its notable battles in the order they were fought,
---each pointing to the next (`next`), and at their end what the war left to find: the old capital if one
---was taken, else the fleet one side lost, else a cache of the losers'.
---
---Where a faction rose is remembered too: its founder gives the first station there its name.
---@class HistoryLegends
local Legends = {}

---The kinds of legend: a battle, what a war's trail may end at, where a faction rose, an admiral's flagship
---(`ShipLegends`), and good the player did at a place (`LiveDeeds`).
Legends.Kind = { Battle = "battle", Capital = "capital", Fleet = "fleet", Cache = "cache", Cradle = "cradle",
    Flagship = "flagship", Honour = "honour" }

local TRAIL_ENDS = { capital = true, fleet = true, cache = true }

---Whether a legend is what a war left to find at its trail's end.
---@param legend CivLegend
---@return boolean
function Legends.isTrailEnd(legend) return TRAIL_ENDS[legend.kind] == true end

---What came of a battle for the system it was fought in. A deed is the player's: over a realm's ships, as a
---crime before its law, or over raiders.
Legends.Outcome = { Capital = "capital", Conquest = "conquest", Seizure = "seizure", Raid = "raid", Battle = "battle",
    Deed = "deed", Crime = "crime", Defence = "defence" }

---@class CivLegend
---@field id integer Its index in `legends`
---@field kind string A `Legends.Kind`
---@field system integer|nil Where it lies; nil for a flagship whose admiral's deed has no place
---@field year number The year it is told of: a battle's outcome, or when it was last fought over
---@field war integer|nil The war's event
---@field event integer|nil The event it tells of (a battle's outcome, the capital's fall)
---@field remnant integer|nil A battle's battlefield (`CivRemnant.id`)
---@field outcome string|nil A battle's `Legends.Outcome`; for an honour what was done (`PlayerDeed.kind`)
---@field sides integer[] The factions: the losing side first; a cradle's or a flagship's own alone
---@field lost number[] The ships each side lost, as `sides`
---@field figures integer[] Who took part: the outcome's admiral, else who declared it; a founder; a flagship's admiral
---@field victor integer|nil The winning side's admiral
---@field defender integer|nil The losing side's
---@field notable boolean Whether it is named, voiced and on its war's trail
---@field name string|nil
---@field next integer|nil The legend its trail goes on to
---@field ship string|nil A flagship's name without its numeral
---@field numeral integer|nil Which flagship of that name of its faction it is
---@field live boolean|nil The running game's (`ShipLegends.lead`, `LiveLegends`), not of the past
---@field who string|nil The player, as a battle of theirs calls them
---@field at number[]|nil Where in its system a live battle was fought: { x, y, z }
---@field gone boolean|nil It was lost
---@field fight integer|nil The player's fight it tells of (`PlayerFight.id`)
---@field open boolean|nil Whether that fight cost ships in the last tick
---@field own number|nil The ships of their own the player lost in it
---@field weight number|nil What a deed of the player's weighs against another for a name (`LiveDeeds`)
---@field played number|nil Seconds of play it was done at
---@field site string|nil The station an honour is about

---The legends' ruleset.
---@return table
function Legends.rules() return require("Config.Gen.Rulesets.History.StandardLegends") end

local ruleset = Legends.rules

---A setting of the ruleset, the same for the whole history.
---@param name string
---@return any
function Legends.setting(name) return RuleEvaluator.evaluate(nil, ruleset()[name], nil, name) end

local setting = Legends.setting

-- Names ---------------------------------------------------------------------------------------------

-- The salt of a legend's RNG for the ore field near it.
local FIELD = 31

---The words a legend's name may hold.
---@param model CivModel
---@param legend CivLegend
---@return table<string, string>
local function wordsOf(model, legend)
    local system, victor, defender = model.systems[legend.system], model.figures[legend.victor],
        model.figures[legend.defender]
    local founder = legend.kind == Legends.Kind.Cradle and model.figures[legend.figures[1]]
    local loser, winner = model.factions[legend.sides[1]], model.factions[legend.sides[2]]
    return {
        system = system and (system.name or "system " .. system.id),
        victor = victor and victor.family, defender = defender and defender.family,
        loser = loser and loser.name, winner = winner and winner.name, founder = founder and founder.family,
        who = legend.who, site = legend.site,
    }
end

---The RNG a legend's own words are drawn with: the same for the same history and legend, and apart from the
---model's streams.
---@param model CivModel
---@param id integer
---@param salt integer|nil For another of the legend's draws
---@return RNG
function Legends.rngOf(model, id, salt)
    return RNG.Create((model.streamSeed or 1) + id * 7919 + (salt or 0) * 104729)
end

---Fills in a template's words; nil when one is missing.
---@param template string
---@param words table<string, string>
---@return string|nil
function Legends.fill(template, words)
    local whole = true
    local text = template:gsub("{(%a+)}", function(word)
        if not words[word] then whole = false end
        return words[word]
    end)
    return whole and text or nil
end

---The templates of `rule` (by the context's voice) whose words are all there, filled in.
---@param rule Rule A `ByType` rule over voices
---@param voice string
---@param words table<string, string>
---@return { value: string, weight: number }[] values, GenerationContext context
function Legends.filled(rule, voice, words)
    local context = GenerationContext()
    context:set("voice", voice)
    local list = RuleEvaluator.evaluate(nil, rule, context, "voice")
    local values = {}
    for _, v in ipairs(list and list.values or {}) do
        local text = Legends.fill(v.value, words)
        if text then values[#values + 1] = { value = text, weight = v.weight } end
    end
    return values, context
end

---Draws one of a rule's templates whose words are all there (`filled`).
---@param rng RNG
---@param rule Rule A `ByType` rule over voices
---@param voice string
---@param words table<string, string>
---@return string|nil
function Legends.draw(rng, rule, voice, words)
    local values, context = Legends.filled(rule, voice, words)
    if #values == 0 then return nil end
    return RuleEvaluator.evaluate(rng, { type = Enums.Gen.Rule.Weighted, values = values }, context, "names")
end

---How the legend's losing side tells its history (`NameCulture.voice`).
---@param model CivModel
---@param legend CivLegend
---@return string
function Legends.voiceOf(model, legend)
    return Legends.voiceOfFaction(model, legend.sides[1])
end

---How a faction tells its history (`NameCulture.voice`).
---@param model CivModel
---@param id integer|nil
---@return string
function Legends.voiceOfFaction(model, id)
    local teller = id and model.factions[id]
    return teller and teller.culture and teller.culture.voice or "annals"
end

---@param model CivModel
---@param legend CivLegend
local function nameIt(model, legend)
    local names = ruleset().names[legend.kind]
    if legend.kind == Legends.Kind.Battle or legend.kind == Legends.Kind.Honour then names = names[legend.outcome] end
    local name = Legends.draw(Legends.rngOf(model, legend.id), names, Legends.voiceOf(model, legend),
        wordsOf(model, legend))
    legend.name = name and name:gsub("^%l", string.upper)
end

---The name a battle gives an ore field near it, for the admiral who lost or won it, or for the player who
---did; an honour gives it its own. Nil when the history knows none of them.
---@param model CivModel
---@param legend CivLegend
---@return string|nil
function Legends.fieldName(model, legend)
    if legend.kind == Legends.Kind.Honour then return legend.name end
    local rules = legend.who and ruleset().deedFields or ruleset().fields
    local name = Legends.draw(Legends.rngOf(model, legend.id, FIELD), rules, Legends.voiceOf(model, legend),
        wordsOf(model, legend))
    return name and (name:gsub("^%l", string.upper))
end

---A named legend with its year: "The Fall of Vuweis Prime, 2311".
---@param legend CivLegend
---@return string
function Legends.title(legend)
    return string.format("%s, %d", legend.name, math.floor(legend.year))
end

-- Reading the history -------------------------------------------------------------------------------

local RANK = { capital = 4, conquest = 3, seizure = 2, raid = 1 }

---What each war's fighting came to: by war and system, the event that settled it (a capital taken before a
---conquest, a seizure, a raid; the last of several alike), and by war the last capital taken in it.
---@param model CivModel
---@return table<integer, table<integer, CivEvent>> outcomes, table<integer, CivEvent> capitals
local function outcomesOf(model)
    local Kind, Outcome = CivModel.Kind, Legends.Outcome
    local kinds = { [Kind.Conquest] = Outcome.Conquest, [Kind.Seizure] = Outcome.Seizure, [Kind.Raid] = Outcome.Raid }
    local outcomes, capitals = {}, {}
    local ranks = {}
    for _, e in ipairs(model.events) do
        local what = kinds[e.kind]
        if what and e.cause and e.place then
            if e.outcome == "capital" then
                what = Outcome.Capital
                capitals[e.cause] = e
            end
            local at, rank = outcomes[e.cause], ranks[e.cause]
            if not at then
                at, rank = {}, {}
                outcomes[e.cause], ranks[e.cause] = at, rank
            end
            if RANK[what] >= (rank[e.place] or 0) then at[e.place], rank[e.place] = e, RANK[what] end
        end
    end
    return outcomes, capitals
end

---Whether a figure is one of a faction's admirals: at any time, or in `year`. One who became ruler (`rose`)
---was an admiral until then.
---@param figure CivFigure
---@param year number|nil
---@return boolean
function Legends.isAdmiral(figure, year)
    if figure.rose then return not year or year < figure.rose end
    return figure.role == "admiral"
end

---The admirals the history knows, by faction, in id order.
---@param model CivModel
---@return table<integer, CivFigure[]>
local function admiralsOf(model)
    local by = {}
    for _, f in ipairs(model.figures) do
        if Legends.isAdmiral(f) then
            by[f.faction] = by[f.faction] or {}
            table.insert(by[f.faction], f)
        end
    end
    return by
end

-- A figure is made between 25 and 45: at this age they have surely taken up their role.
local SERVING_AGE = 45

---The admiral a faction had in a year, as far as the history knows one.
---@return integer|nil
local function admiralIn(admirals, faction, year)
    for _, f in ipairs(admirals[faction] or {}) do
        if Legends.isAdmiral(f, year) and f.born + SERVING_AGE <= year
            and (f.died or f.diesAt or math.huge) >= year then return f.id end
    end
    return nil
end

---The admiral a faction has in a year, as far as the history knows one.
---@param model CivModel
---@param faction integer
---@param year number
---@return integer|nil
function Legends.admiralAt(model, faction, year) return admiralIn(admiralsOf(model), faction, year) end

---The ships each side of a battlefield lost: its `faction`'s and its `other`'s. One without each side's
---losses is split evenly.
---@param r CivRemnant
---@return number faction, number other
local function lossesOf(r)
    if not (r.lostA and r.lostB) then return r.amount * 0.5, r.amount * 0.5 end
    return r.lostA, r.lostB
end

---A battle of a war, from the battlefield it left.
---@param model CivModel
---@param r CivRemnant
---@param outcome CivEvent|nil
---@param admirals table<integer, CivFigure[]>
---@return CivLegend
local function battleOf(model, r, outcome, admirals)
    local a, b = lossesOf(r)
    local loser, winner = r.faction, r.other
    if outcome then
        winner, loser = outcome.actors[1], outcome.actors[2]
    elseif b > a then
        loser, winner = r.other, r.faction
    end
    local declared = model.events[r.cause]
    local what = Legends.Outcome.Battle
    if outcome then what = outcome.outcome == "capital" and Legends.Outcome.Capital or outcome.kind end
    local year = outcome and outcome.year or r.last
    local figures = outcome and #outcome.figures > 0 and outcome.figures or declared.figures
    return {
        kind = Legends.Kind.Battle, system = r.system, year = year, war = r.cause, event = outcome and outcome.id,
        remnant = r.id, outcome = what, sides = { loser, winner },
        lost = loser == r.faction and { a, b } or { b, a }, figures = { table.unpack(figures) },
        victor = outcome and outcome.figures[1] or admiralIn(admirals, winner, year),
        defender = admiralIn(admirals, loser, year), notable = false,
    }
end

-- Making them ---------------------------------------------------------------------------------------

local function earlier(a, b)
    if a.year ~= b.year then return a.year < b.year end
    return a.remnant < b.remnant
end

local function costOf(battle) return battle.lost[1] + battle.lost[2] end

---Marks a war's battles that are remembered: its costliest (and those that cost at least `share` of it), and
---those the annals tell of; the weightiest `maxPerWar` of them. Returns them in the order they were fought.
---@param battles CivLegend[]
---@param notable table<integer, boolean> The annals' notable events
---@param maxPerWar integer
---@param share number
---@return CivLegend[]
local function remember(battles, notable, maxPerWar, share)
    local costliest = battles[1]
    for _, b in ipairs(battles) do
        if costOf(b) > costOf(costliest) then costliest = b end
    end
    local trail = {}
    for _, b in ipairs(battles) do
        if costOf(b) >= costOf(costliest) * share or (b.event and notable[b.event]) then trail[#trail + 1] = b end
    end
    local function weight(b)
        return b == costliest and 2 or b.outcome == Legends.Outcome.Capital and 1 or 0
    end
    table.sort(trail, function(a, b)
        if weight(a) ~= weight(b) then return weight(a) > weight(b) end
        if costOf(a) ~= costOf(b) then return costOf(a) > costOf(b) end
        return a.remnant < b.remnant
    end)
    for i = #trail, maxPerWar + 1, -1 do trail[i] = nil end
    table.sort(trail, earlier)
    for _, b in ipairs(trail) do b.notable = true end
    return trail
end

---What a war's trail ends at (see the module's own comment).
---@param model CivModel
---@param trail CivLegend[]
---@param capital CivEvent|nil The capital taken in the war
---@param id integer The id it will have
---@param fleetShips number
---@param admirals table<integer, CivFigure[]>
---@return CivLegend
local function trailEnd(model, trail, capital, id, fleetShips, admirals)
    local last = trail[#trail]
    if capital then
        local loser = capital.actors[2]
        return { kind = Legends.Kind.Capital, system = capital.place, year = capital.year, war = last.war,
            event = capital.id,
            sides = { loser, capital.actors[1] }, lost = { 0, 0 }, figures = { table.unpack(capital.figures) },
            victor = capital.figures[1], defender = admiralIn(admirals, loser, capital.year), notable = true }
    end
    local most, side = nil, nil
    for _, b in ipairs(trail) do
        for i = 1, 2 do
            if b.lost[i] >= fleetShips and (not most or b.lost[i] > most.lost[side]) then most, side = b, i end
        end
    end
    if most then
        local other = 3 - side
        local owner = side == 1 and most.defender or most.victor
        return { kind = Legends.Kind.Fleet, system = most.system, year = most.year, war = most.war, event = most.event,
            sides = { most.sides[side], most.sides[other] }, lost = { most.lost[side], 0 },
            figures = { owner }, victor = side == 1 and most.victor or most.defender, defender = owner, notable = true }
    end
    -- Hidden a jump away from where the war was lost.
    local lost = model.systems[last.system]
    local links = lost.open or lost.links
    local system = #links > 0 and links[Legends.rngOf(model, id, 1):getInt(1, #links)] or last.system
    return { kind = Legends.Kind.Cache, system = system, year = last.year, war = last.war, sides = { last.sides[1],
        last.sides[2] },
        lost = { 0, 0 }, figures = { last.defender }, victor = last.victor, defender = last.defender, notable = true }
end

---Adds a legend at the end, and names it when it is notable.
---@param model CivModel
---@param legend CivLegend
---@return integer id
function Legends.add(model, legend)
    legend.id = #model.legends + 1
    model.legends[legend.id] = legend
    if legend.notable and not legend.name then nameIt(model, legend) end
    return legend.id
end

---Makes a finished history's legends, war by war in the order the wars were declared.
---@param model CivModel
---@param annals Annals|nil The history's annals; without them its events are scored here
---@return CivLegend[]
function Legends.compile(model, annals)
    model.legends = {}
    if not annals then
        annals = Annals(model)
        annals:score()
    end
    local minShips, maxPerWar, fleetShips = setting("minShips"), setting("maxPerWar"), setting("fleetShips")
    local share = setting("trailShare")
    local outcomes, capitals = outcomesOf(model)
    local admirals = admiralsOf(model)
    local byWar, wars = {}, {}
    for _, r in ipairs(model.remnants) do
        if r.kind == CivModel.Remnant.Battlefield and r.cause and r.other and r.amount >= minShips then
            local battles = byWar[r.cause]
            if not battles then
                battles = {}
                byWar[r.cause], wars[#wars + 1] = battles, r.cause
            end
            battles[#battles + 1] = battleOf(model, r, outcomes[r.cause] and outcomes[r.cause][r.system], admirals)
        end
    end
    table.sort(wars)
    for _, war in ipairs(wars) do
        local battles = byWar[war]
        table.sort(battles, earlier)
        local trail = remember(battles, annals.notable, maxPerWar, share)
        for _, b in ipairs(battles) do Legends.add(model, b) end
        local id = #model.legends + 1
        Legends.add(model, trailEnd(model, trail, capitals[war], id, fleetShips, admirals))
        for i, b in ipairs(trail) do b.next = trail[i + 1] and trail[i + 1].id or id end
    end
    for _, f in ipairs(model.factions) do
        local event = f.cradle and f.foundingEvent and model.events[f.foundingEvent]
        if event and #event.figures > 0 then
            Legends.add(model, { kind = Legends.Kind.Cradle, system = f.cradle, year = event.year, event = event.id,
                sides = { f.id }, lost = { 0 }, figures = { event.figures[1] }, notable = true })
        end
    end
    require("Shared.History.ShipLegends").compile(model)
    return model.legends
end

---Gives a model saved before legends the ones its history left.
---@param model CivModel
function Legends.ensure(model)
    if model.legends then return end
    -- Its battlefields know only their sum: what they gain from here on adds to an even split.
    for _, r in ipairs(model.remnants) do
        if r.kind == CivModel.Remnant.Battlefield and not (r.lostA and r.lostB) then r.lostA, r.lostB = lossesOf(r) end
    end
    Legends.compile(model)
end

-- Looking them up -----------------------------------------------------------------------------------

---The index of a model's legends by system and by battlefield, kept up as legends are added.
---@param model CivModel
---@return { at: table<integer, CivLegend[]>, ofRemnant: table<integer, CivLegend> }
local function index(model)
    local legends = model.legends or {}
    local idx = model.legendIndex
    if not idx or idx.of ~= legends then
        idx = { of = legends, upTo = 0, at = {}, ofRemnant = {} }
        model.legendIndex = idx
    end
    for id = idx.upTo + 1, #legends do
        local legend = legends[id]
        if legend.system then
            idx.at[legend.system] = idx.at[legend.system] or {}
            table.insert(idx.at[legend.system], legend)
        end
        if legend.remnant then idx.ofRemnant[legend.remnant] = legend end
    end
    idx.upTo = #legends
    return idx
end

local NONE = {}

---The legends of a system, in id order.
---@param model CivModel
---@param systemId integer
---@return CivLegend[]
function Legends.at(model, systemId)
    return index(model).at[systemId] or NONE
end

---The legend of a battlefield, or nil.
---@param model CivModel
---@param remnant CivRemnant
---@return CivLegend|nil
function Legends.ofRemnant(model, remnant)
    return index(model).ofRemnant[remnant.id]
end

return Legends
