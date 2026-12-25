local Legends = require("Shared.History.Legends")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

-- Design: doc/script/history.md (Famous ships)

---The flagships a history remembers, legends of their own: each admiral with a deed to their name had one. A
---faction hands a famous name on: the next ship of that name takes the next numeral ("Vigilant IV" after
---three earlier). The live game's lead warships take their names from here too (`lead`). Plain data in, plain
---data out; nothing is drawn from the model's own streams.
---@class HistoryShipLegends
local ShipLegends = {}

-- Salts of a legend's RNG: a flagship's name, and which name a live ship takes.
local NAME, LIVE = 41, 42

local NUMERALS = { { 1000, "M" }, { 900, "CM" }, { 500, "D" }, { 400, "CD" }, { 100, "C" }, { 90, "XC" }, { 50, "L" },
    { 40, "XL" }, { 10, "X" }, { 9, "IX" }, { 5, "V" }, { 4, "IV" }, { 1, "I" } }

---@param n integer
---@return string
function ShipLegends.roman(n)
    local out = ""
    for _, numeral in ipairs(NUMERALS) do
        while n >= numeral[1] do out, n = out .. numeral[2], n - numeral[1] end
    end
    return out
end

---The flagships of a faction, in id order.
---@param model CivModel
---@param faction integer
---@return CivLegend[]
function ShipLegends.of(model, faction)
    local out = {}
    for _, legend in ipairs(model.legends or {}) do
        if legend.kind == Legends.Kind.Flagship and legend.sides[1] == faction then out[#out + 1] = legend end
    end
    return out
end

---Adds a flagship to the legends, as the next of its name among its faction's `earlier` ones.
---@param model CivModel
---@param earlier CivLegend[]
---@param ship string Its name without a numeral
---@param legend CivLegend Without its kind and name
---@return CivLegend
local function christen(model, earlier, ship, legend)
    local count = 1
    for _, other in ipairs(earlier) do
        if other.ship == ship then count = count + 1 end
    end
    legend.kind, legend.ship, legend.numeral, legend.notable = Legends.Kind.Flagship, ship, count, true
    legend.name = count > 1 and ship .. " " .. ShipLegends.roman(count) or ship
    legend.lost = { 0 }
    Legends.add(model, legend)
    return legend
end

---An admiral's greatest deed, one with a place before any without.
---@param model CivModel
---@param admiral CivFigure
---@return CivEvent|nil
local function deedOf(model, admiral)
    local best
    for _, id in ipairs(admiral.deeds) do
        local e = model.events[id]
        local better = not best or (e.place ~= nil and best.place == nil)
            or ((e.place ~= nil) == (best.place ~= nil) and e.magnitude > best.magnitude)
        if better then best = e end
    end
    return best
end

---The names a faction's ships bear, each with its bearers' fame, the famous ones first.
---@param model CivModel
---@param ships CivLegend[]
---@return { value: string, weight: number, latest: CivLegend }[]
local function famous(model, ships)
    local names, byName = {}, {}
    for _, legend in ipairs(ships) do
        local admiral = model.figures[legend.figures[1]]
        local entry = byName[legend.ship]
        if not entry then
            entry = { value = legend.ship, weight = 0, latest = legend }
            byName[legend.ship], names[#names + 1] = entry, entry
        end
        if not legend.live then
            entry.weight, entry.latest = entry.weight + (admiral and admiral.fame or 0), legend
        end
    end
    table.sort(names, function(a, b)
        if a.weight ~= b.weight then return a.weight > b.weight end
        return a.latest.id < b.latest.id
    end)
    return names
end

---Makes a finished history's flagships, admiral by admiral in the order they lived.
---@param model CivModel
function ShipLegends.compile(model)
    local rules = Legends.rules()
    local least = Legends.setting("shipFame")
    local byFaction = {}
    for _, admiral in ipairs(model.figures) do
        local deed = Legends.isAdmiral(admiral) and deedOf(model, admiral)
        if deed then
            local ships = byFaction[admiral.faction] or {}
            byFaction[admiral.faction] = ships
            local rng = Legends.rngOf(model, #model.legends + 1, NAME)
            local top = famous(model, ships)[1]
            local ship = top and top.weight >= least and RuleEvaluator.evaluate(rng, rules.passOn, nil, "passOn")
                and top.value or nil
            if not ship then
                local faction = model.factions[admiral.faction]
                ship = Legends.draw(rng, rules.ships, Legends.voiceOfFaction(model, admiral.faction), {
                    family = admiral.family, word = faction.culture and faction.culture:word(rng, 2),
                })
            end
            if ship then
                ships[#ships + 1] = christen(model, ships, ship, { system = deed.place, year = deed.year,
                    event = deed.id, sides = { admiral.faction }, figures = { admiral.id } })
            end
        end
    end
end

---The name of a faction's lead warship in a live system: the one it has there already, or a famous name of
---its history with the next numeral. It is remembered as a legend, so the numerals go on from it, until it is
---lost (`ShipLegends.lose`). Nil for a faction no flagship is told of.
---@param model CivModel
---@param faction integer
---@param systemId integer
---@return CivLegend|nil
function ShipLegends.lead(model, faction, systemId)
    local ships = ShipLegends.of(model, faction)
    if #ships == 0 then return nil end
    for _, legend in ipairs(ships) do
        if legend.live and legend.system == systemId and not legend.gone then return legend end
    end
    local names = famous(model, ships)
    for i = #names, Legends.setting("shipNames") + 1, -1 do names[i] = nil end
    for _, entry in ipairs(names) do entry.weight = entry.weight + 1 end
    local rng = Legends.rngOf(model, #model.legends + 1, LIVE)
    local pick = RuleEvaluator.evaluate(rng, { type = Enums.Gen.Rule.Weighted, values = names }, nil, "ships")
    local after
    for _, entry in ipairs(names) do
        if entry.value == pick then after = entry.latest end
    end
    -- What it is named for: the admiral who bore the name before, and their deed.
    return christen(model, ships, pick, { system = systemId, year = model.year, event = after.event,
        sides = { faction }, figures = { after.figures[1] }, live = true })
end

---A live flagship was lost: the faction's next lead warship there takes another numeral.
---@param legend CivLegend
function ShipLegends.lose(legend) legend.gone = true end

return ShipLegends
