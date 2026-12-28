local Narrator = require("Shared.History.Narrator")
local Legends = require("Shared.History.Legends")

-- Design: doc/script/history.md

---Tells a legend (`CivLegend`) when it is found: the lines a battle's site holds, in its losing side's
---voice, and the last entries of the captains lost there, each in their own side's. The words come from the
---legends' ruleset, drawn with an RNG of the legend's own: the same legend reads the same on every visit.
---Plain data in, text out.
---@class HistoryLegendTeller
local LegendTeller = {}

local ruleset = Legends.rules

-- Salts of the legend's RNG, apart from its name's and its trail's.
local SITE, CAPTAINS = 11, 12

-- More than the entries a side's captains have to say.
local ENTRIES = 256

local function whole(ships) return tostring(math.floor((ships or 0) + 0.5)) end

---A figure's name with their title, or nil for one the history does not know.
local function figure(model, id) return id and model.figures[id] and Narrator.figureName(model, id) or nil end

---The text with a capital at the start of each sentence (a name filled in may start with "the").
local function capitalise(text)
    return (text:gsub("^%l", string.upper):gsub("([%.!?] )(%l)", function(stop, c) return stop .. c:upper() end))
end

-- What raiders without a realm are called where a side's name goes.
local RAIDERS = "the raiders"

---@param model CivModel
---@param id integer|nil 0 for raiders without a realm
---@return string
local function sideName(model, id) return id == 0 and RAIDERS or Narrator.factionName(model, id) end

---The battle's own event, or for one that settled nothing what the history knows of it. A live battle's counts
---the ships of the whole fight: the chronicle has one for each tick of it.
---@param model CivModel
---@param legend CivLegend
---@return CivEvent
local function eventOf(model, legend)
    local event = legend.event and model.events[legend.event]
    if event and not (legend.live and legend.kind == Legends.Kind.Battle) then return event end
    -- A fight of the player's among others counts all it cost; one they fought alone what they destroyed.
    local fight = legend.who and event and event.outcome
    local actors = {}
    for _, id in ipairs(legend.sides) do actors[#actors + 1] = id > 0 and id or nil end
    return { kind = event and event.kind or "battle", year = legend.year, figures = {}, who = legend.who,
        actors = actors, place = legend.system, outcome = fight or nil,
        magnitude = fight and legend.weight or legend.lost[1] + (legend.lost[2] or 0) }
end

---What a legend tells of, as a line of the history.
---@param model CivModel
---@param legend CivLegend
---@return string
function LegendTeller.line(model, legend) return Narrator.line(model, eventOf(model, legend)) end

---Whom or what a place or ship with a legend's name honours: a cradle's founder, the admiral whose flagship
---bore the name, else the legend itself.
---@param model CivModel
---@param legend CivLegend
---@return string
function LegendTeller.honours(model, legend)
    local person = legend.kind == Legends.Kind.Cradle or legend.kind == Legends.Kind.Flagship
    return person and figure(model, legend.figures[1]) or Legends.title(legend)
end

---The line a legend's trail goes on with, told by faction `teller`; nil at its end.
---@param model CivModel
---@param legend CivLegend
---@param teller integer
---@return string|nil
function LegendTeller.onward(model, legend, teller)
    local onto = legend.next and model.legends[legend.next]
    if not onto then return nil end
    local where = onto.system == legend.system and "here"
        or "at " .. Narrator.systemName(model, onto.system)
    local line = Legends.draw(Legends.rngOf(model, legend.id, SITE), ruleset().onward[onto.kind],
        Legends.voiceOfFaction(model, teller), { where = where, whose = onto.sides[1] == teller and "our" or "their" })
    return line and capitalise(line)
end

---What a legend's site tells, a line each. A battle's: how the war came about, what happened, what it cost,
---who led, and where the trail goes on. A trail's end: the war, a capital's fall, and what was left.
---@param model CivModel
---@param legend CivLegend
---@return string[]
function LegendTeller.site(model, legend)
    local teller = legend.sides[1]
    local rng = Legends.rngOf(model, legend.id, SITE)
    local voice = Legends.voiceOfFaction(model, teller)
    local words = { lost = whole(legend.lost[1]), theirs = legend.sides[2] and whole(legend.lost[2]),
        defender = figure(model, legend.defender), victor = figure(model, legend.victor) }
    local lines = {}
    local war = legend.war and model.events[legend.war]
    if war then lines[#lines + 1] = Narrator.line(model, war, teller) end
    if legend.kind ~= Legends.Kind.Battle then
        if legend.kind == Legends.Kind.Capital then
            lines[#lines + 1] = Narrator.line(model, eventOf(model, legend), teller)
        end
        words.loser, words.winner = sideName(model, teller), sideName(model, legend.sides[2])
        local line = Legends.draw(rng, ruleset().found[legend.kind], voice, words)
        lines[#lines + 1] = line and capitalise(line)
        return lines
    end
    lines[#lines + 1] = Narrator.line(model, eventOf(model, legend), teller)
    if legend.lost[1] + (legend.lost[2] or 0) > 0 then
        local losses = legend.sides[2] and ruleset().losses or ruleset().deedLosses
        lines[#lines + 1] = Legends.draw(rng, losses, voice, words)
    end
    for _, rule in ipairs(ruleset().command) do
        local line = Legends.draw(rng, rule, voice, words)
        if line then
            lines[#lines + 1] = line
            break
        end
    end
    lines[#lines + 1] = LegendTeller.onward(model, legend, teller)
    return lines
end

---The last entry of the `nth` captain a side lost at a legend's site. A side's captains each say something
---else, as far as its words go.
---@param model CivModel
---@param legend CivLegend
---@param side integer 1 the losing side, 2 the winning one
---@param nth integer
---@return string|nil line
---@return integer|nil key The entry's own number: the same on every visit, and another for every other entry
function LegendTeller.captain(model, legend, side, nth)
    local own, other = legend.sides[side], legend.sides[3 - side]
    local admirals = { figure(model, legend.defender), figure(model, legend.victor) }
    local told = legend.who and "deed" or side == 1 and "loser" or "winner"
    local values = Legends.filled(ruleset().captain[told],
        Legends.voiceOfFaction(model, own), {
            us = sideName(model, own), them = sideName(model, other), who = legend.who,
            admiral = admirals[side], enemy = admirals[3 - side],
        })
    if #values == 0 then return nil end
    -- The legend's own order of them.
    local rng = Legends.rngOf(model, legend.id, CAPTAINS + side)
    for i = #values, 2, -1 do
        local j = rng:getInt(1, i)
        values[i], values[j] = values[j], values[i]
    end
    local entry = (nth - 1) % #values + 1
    local line = string.format("%d, %s. %s", math.floor(legend.year), Narrator.systemName(model, legend.system),
        capitalise(values[entry].value))
    return line, (legend.id * 2 + side - 1) * ENTRIES + entry
end

return LegendTeller
