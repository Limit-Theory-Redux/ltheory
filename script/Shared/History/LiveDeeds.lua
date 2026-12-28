local CivModel = require("Shared.History.CivModel")
local Legends = require("Shared.History.Legends")
local LiveEntries = require("Shared.History.LiveEntries")

local Kind, Outcome = CivModel.Kind, Legends.Outcome

-- Design: doc/script/history.md (The player's deeds)

---What the player did that the history keeps: a fight they took part in that cost enough ships, a station they
---saved, founded or brought what it had run out of, a trail followed to its end. Each is one line of the
---chronicle; the strongest of an evening in a system gives a place its name. Plain data in, plain data out.
---@class HistoryLiveDeeds
local LiveDeeds = {}

---@class PlayerDeed
---@field kind string "fight", or an outcome of `CivModel.Kind.GoodDeed`, or "built"
---@field system integer
---@field realm integer|nil Whose place it was: a faction of the history
---@field site string|nil The station's name, or the trail's end's
---@field good string|nil What a station had run out of
---@field at number[]|nil { x, y, z } in the live system
---@field id integer|nil A fight's own number (`PlayerFight.id`)
---@field sides PlayerFightSide[]|nil A fight's
---@field lost integer|nil A fight's losses, all together
---@field kills integer|nil The ships the player destroyed in it
---@field crime boolean|nil Whether it was one before the law

---What a deed weighs against another for a name: the ships a fight cost, the ruleset's `deedWeight` for the rest.
---@param deed PlayerDeed
---@return number
local function weightOf(deed)
    if deed.kind == "fight" then return deed.lost end
    return require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator").evaluate(nil,
        Legends.rules().deedWeight[deed.kind], nil, deed.kind)
end

---The player's deeds with a name, in the order they were done.
---@param model CivModel
---@return CivLegend[]
function LiveDeeds.named(model)
    local out = {}
    for _, legend in ipairs(model.legends or {}) do
        if legend.live and legend.who and legend.notable then out[#out + 1] = legend end
    end
    return out
end

---A legend's weight; one from before deeds were weighed goes by its losses.
---@param legend CivLegend
---@return number
local function weight(legend) return legend.weight or (legend.lost[1] or 0) + (legend.lost[2] or 0) end

---The name of a deed goes: the place is called as before when it is next made.
---@param model CivModel
---@param legend CivLegend
local function forget(model, legend)
    legend.notable = false
    local event = legend.event and model.events[legend.event]
    if event and event.legend == legend.id then event.legend = nil end
end

---Whether a deed of this weight may have a name: the strongest of its system and evening does, and the
---galaxy keeps `mostNames`. Those that give way to it lose theirs.
---@param model CivModel
---@param system integer
---@param weighs number
---@param played number Seconds of play
---@return boolean
local function takesName(model, system, weighs, played)
    local named, evening = LiveDeeds.named(model), Legends.setting("eveningS")
    local beaten
    for _, legend in ipairs(named) do
        if legend.system == system and played - (legend.played or 0) < evening then
            if weight(legend) >= weighs then return false end
            beaten = legend
        end
    end
    if not beaten and #named >= Legends.setting("mostNames") then
        for _, legend in ipairs(named) do
            if not beaten or weight(legend) < weight(beaten) then beaten = legend end
        end
        if weight(beaten) > weighs then return false end
    end
    if beaten then forget(model, beaten) end
    return true
end

---Gives a deed's event a legend, if it may have one.
---@param model CivModel
---@param legend CivLegend
---@param weighs number
---@param played number
local function remember(model, legend, weighs, played)
    if not model.legends or not takesName(model, legend.system, weighs, played) then return end
    legend.year, legend.figures, legend.notable, legend.live = model.year, {}, true, true
    legend.weight, legend.played = weighs, played
    model.events[legend.event].legend = Legends.add(model, legend)
end

---The sides of a fight for the history, the one that lost most first: faction ids, 0 for raiders and others
---without a realm. The player's own losses are apart.
---@param deed PlayerDeed
---@return integer[] sides, number[] lost, number own
local function sidesOf(deed)
    local list, own = {}, 0
    for _, side in ipairs(deed.sides) do
        if side.key == "own" then
            own = side.lost
        else
            list[#list + 1] = { id = type(side.key) == "number" and side.key or 0, lost = side.lost,
                raiders = side.key == "raiders" }
        end
    end
    table.sort(list, function(a, b)
        if a.lost ~= b.lost then return a.lost > b.lost end
        return a.id > b.id
    end)
    local sides, lost = {}, {}
    for i = 1, math.min(#list, 2) do sides[i], lost[i] = list[i].id, list[i].lost end
    if #sides == 0 then sides[1], lost[1] = 0, 0 end
    return sides, lost, own
end

---The event of a fight: the player's own entry of the ships they destroyed when that is all of it, else a line
---of its own.
---@param model CivModel
---@param deed PlayerDeed
---@param sides integer[]
---@param who string|nil
---@param played number|nil
---@return integer id
local function fightEvent(model, deed, sides, who, played)
    if #deed.sides == 1 and sides[1] > 0 and deed.kills == deed.lost then
        local entry = LiveEntries.find(model, Kind.Deed, { actors = { sides[1] }, place = deed.system, who = who })
        if entry then return entry.id end
    end
    local actors = {}
    for _, id in ipairs(sides) do
        if id > 0 then actors[#actors + 1] = id end
    end
    local id = model:record(Kind.Deed, { actors = actors, place = deed.system, magnitude = deed.lost, who = who,
        outcome = sides[1] == 0 and "raiders" or "fight" })
    model.events[id].played, model.events[id].fight = played, deed.id
    return id
end

---@param model CivModel
---@param id integer
---@return CivEvent|nil
local function eventOfFight(model, id)
    for i = #model.events, math.max(1, #model.events - 400), -1 do
        if model.events[i].fight == id then return model.events[i] end
    end
    return nil
end

---@param model CivModel
---@param id integer
---@return CivLegend|nil
local function legendOfFight(model, id)
    for i = #(model.legends or {}), 1, -1 do
        local legend = model.legends[i]
        if legend.fight == id then return legend end
        if not legend.live then return nil end
    end
    return nil
end

---A fight of the player's, as it stands: from `playerShips` lost it is told, and what it costs from then on adds
---to it.
---@param model CivModel
---@param deed PlayerDeed
---@param who string|nil
---@param played number|nil
local function fight(model, deed, who, played)
    if deed.lost < Legends.setting("playerShips") then return end
    local sides, lost, own = sidesOf(deed)
    local legend, event = legendOfFight(model, deed.id), eventOfFight(model, deed.id)
    if event and event.magnitude ~= deed.lost then event.magnitude, event.grew = deed.lost, played end
    if legend and legend.notable then
        legend.sides, legend.lost, legend.own, legend.weight = sides, lost, own, deed.lost
        legend.at, legend.open = deed.at or legend.at, true
        return
    end
    -- A battle of the realms with a name of its own is not told twice.
    for i = #(model.legends or {}), 1, -1 do
        local other = model.legends[i]
        if not other.live then break end
        if other.system == deed.system and not other.who and other.kind == Legends.Kind.Battle
            and other.year >= model.year - 0.01 then
            return
        end
    end
    local id = event and event.id or fightEvent(model, deed, sides, who, played)
    remember(model, { kind = Legends.Kind.Battle, system = deed.system, event = id, sides = sides, lost = lost,
        own = own, fight = deed.id, open = true, at = deed.at, who = who or Legends.setting("nameless"),
        outcome = deed.crime and Outcome.Crime or sides[1] == 0 and Outcome.Defence or Outcome.Deed },
        deed.lost, played or 0)
end

---Whether a fight of the player's in a system has a name from the last `within` seconds of play: the battle of
---the realms it was a part of needs none beside it.
---@param model CivModel
---@param system integer
---@param played number|nil
---@param within number
---@return boolean
function LiveDeeds.tells(model, system, played, within)
    for _, legend in ipairs(LiveDeeds.named(model)) do
        if legend.kind == Legends.Kind.Battle and legend.system == system
            and (played or 0) - (legend.played or 0) < within then
            return true
        end
    end
    return false
end

---Writes the player's deeds into the history.
---@param model CivModel
---@param deeds PlayerDeed[]|nil
---@param who string|nil What the player is called
---@param played number|nil Seconds of play
function LiveDeeds.write(model, deeds, who, played)
    -- A fight that cost nothing since the last tick takes nothing more into its entry.
    for _, legend in ipairs(LiveDeeds.named(model)) do legend.open = nil end
    for _, deed in ipairs(deeds or {}) do
        if not model.systems[deed.system] then goto continue end
        if deed.kind == "fight" then
            fight(model, deed, who, played)
            goto continue
        end
        local realm = deed.realm and model.factions[deed.realm] and deed.realm or nil
        local built = deed.kind == "built"
        local id = model:record(built and Kind.Deed or Kind.GoodDeed,
            { actors = { realm }, place = deed.system, outcome = deed.kind, who = who })
        local event = model.events[id]
        event.played, event.site, event.good = played, deed.site, deed.good
        remember(model, { kind = Legends.Kind.Honour, outcome = deed.kind, system = deed.system, event = id,
            sides = { realm or 0 }, lost = { 0 }, at = deed.at, site = deed.site,
            who = who or Legends.setting("nameless") }, weightOf(deed), played or 0)
        ::continue::
    end
end

return LiveDeeds
