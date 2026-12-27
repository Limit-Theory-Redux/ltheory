local Legends = require("Shared.History.Legends")
local LegendTeller = require("Shared.History.LegendTeller")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

-- Design: doc/script/discovery.md (Battle sites of the past)

---What the history's legends (`Shared/History/Legends`) make of the signals `SignalSystem` places: a
---remembered battle's battlefield carries its name, its losers' telling of it and each side's losses; and
---what a war left to find at its trail's end is a signal of its own.
---@class LegendSignals
local LegendSignals = {}

---A side of a signal's site (`SiteSystem`): a history faction's name, the hull style its live faction kind
---builds in (`HullStyleDefs`), and what it lost there.
---@param model CivModel|nil
---@param id integer|nil 0 for raiders without a realm
---@param amount number|nil The ships it lost, when the history knows
---@return SiteSide|nil
function LegendSignals.sideOf(model, id, amount)
    local HullStyleDefs = require("Shared.Definitions.HullStyleDefs")
    if id == 0 then
        local style = HullStyleDefs.forFactionType(Enums.FactionType.Marauders).name
        return { name = "Raiders", style = style, amount = amount }
    end
    local f = id and model and model.factions[id]
    if not f then return nil end
    local Seeder = require("Shared.History.Seeder")
    return { name = (f.name:gsub("^the ", "")), style = HullStyleDefs.forFactionType(Seeder.kindOf(f)).name,
        amount = amount }
end

---The remembered battle a remnant is the field of, or nil.
---@param model CivModel
---@param remnant CivRemnant
---@return CivLegend|nil
function LegendSignals.battleOf(model, remnant)
    local legend = Legends.ofRemnant(model, remnant)
    return legend and legend.notable and legend or nil
end

---How far a battle's signal is still heard, `age` years after it: `strength` when fresh.
---@param strength number
---@param age number
---@return number
function LegendSignals.faded(strength, age)
    local least = Legends.setting("leastStrength")
    if strength <= least then return strength end
    return least + (strength - least) * 0.5 ^ (age / Legends.setting("fadeYears"))
end

---Makes a battlefield's signal spec the remembered battle's. Returns its title.
---@param model CivModel
---@param legend CivLegend
---@param spec table A `SignalComponent` spec
---@return string title
function LegendSignals.tell(model, legend, spec)
    local age = math.max(0, model.year - legend.year)
    local side = LegendSignals.sideOf(model, legend.sides[1])
    spec.legend = legend.id
    spec.year = legend.year
    spec.faction = side and side.name or spec.faction
    spec.strength = LegendSignals.faded(spec.strength, age)
    spec.holds.log = table.concat(LegendTeller.site(model, legend), "\n")
    spec.site.age = age
    spec.site.sides = { LegendSignals.sideOf(model, legend.sides[1], legend.lost[1]),
        LegendSignals.sideOf(model, legend.sides[2], legend.lost[2]) }
    return Legends.title(legend)
end

---The legend of faction `id` rising in system `here`, or nil.
---@param model CivModel
---@param here integer
---@param id integer
---@return integer|nil
function LegendSignals.cradleOf(model, here, id)
    for _, legend in ipairs(Legends.at(model, here)) do
        if legend.kind == Legends.Kind.Cradle and legend.sides[1] == id then return legend.id end
    end
    return nil
end

---The RNG a trail's end is placed and filled with: the legend's own.
---@param model CivModel
---@param legend CivLegend
---@return RNG
function LegendSignals.rngOf(model, legend) return Legends.rngOf(model, legend.id, 21) end

---The legends in system `here` that no other signal stands for, in id order: the ends of trails, then the
---battles of the running game (`LiveLegends`).
---@param model CivModel
---@param here integer
---@return CivLegend[]
function LegendSignals.endsAt(model, here)
    local out = {}
    for _, legend in ipairs(Legends.at(model, here)) do
        local fought = legend.live and legend.kind == Legends.Kind.Battle
        if legend.notable and (fought or Legends.isTrailEnd(legend)) then out[#out + 1] = legend end
    end
    return out
end

---The signal of a trail's end (an old capital, a lost fleet or a war's cache) or of a live battle's field.
---@param model CivModel
---@param legend CivLegend
---@param rng RNG
---@return string title, table spec Without its place, but for a battle that knows where it was fought
function LegendSignals.endOf(model, legend, rng)
    local age = math.max(0, model.year - legend.year)
    local rules = Legends.rules().ends[legend.kind]
    local battle = legend.kind == Legends.Kind.Battle
    local sides = { LegendSignals.sideOf(model, legend.sides[1], legend.lost[1]) }
    if legend.who and not legend.sides[2] then
        sides[2] = { name = legend.who, style = require("Shared.Definitions.HullStyleDefs").forFactionType(nil).name,
            amount = legend.own or 0 }
    elseif battle then
        sides[2] = LegendSignals.sideOf(model, legend.sides[2], legend.lost[2])
    end
    local side, at = sides[1], legend.at or {}
    return Legends.title(legend), {
        kind = battle and "battlefield" or legend.kind, x = at[1], y = at[2], z = at[3],
        legend = legend.id, year = legend.year, faction = side and side.name,
        strength = LegendSignals.faded(RuleEvaluator.evaluate(rng, rules.strength, nil, "strength"), age),
        holds = {
            -- The field of a fight of the player's own holds nothing they have not taken already.
            credits = legend.who and 0 or math.floor(RuleEvaluator.evaluate(rng, rules.credits, nil, "credits")),
            log = table.concat(LegendTeller.site(model, legend), "\n"),
        },
        site = { age = age, sides = sides, amount = battle and legend.lost[1] + (legend.lost[2] or 0) or nil },
    }
end

---The most credits examining a battlefield of the past pays.
---@return number
function LegendSignals.battlefieldCredits() return Legends.setting("battlefieldCredits") end

---The last entry in the log of a ship lost at a battle's site, as its wreck keeps it
---(`WreckLogComponent.history`); nil where no legend is told.
---@param id integer|nil The signal's `legend`
---@param side integer|nil The site's side it flew for
---@param nth integer|nil Which of the side's ships it is
---@return { legend: integer, line: string, key: integer }|nil
function LegendSignals.captainOf(id, side, nth)
    local last = require("Modules.History").Genesis.last
    local model = last and last.model
    local legend = id and side and side <= 2 and model and model.legends and model.legends[id]
    if not legend then return nil end
    local line, key = LegendTeller.captain(model, legend, side, nth or 1)
    return line and { legend = id, line = line, key = key } or nil
end

return LegendSignals
