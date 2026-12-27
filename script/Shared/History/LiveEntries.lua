local CivModel = require("Shared.History.CivModel")
local LiveLegends = require("Shared.History.LiveLegends")

-- Design: doc/script/history.md ("What play writes")

---What the running game writes into the history's record (`CivModel.events`). Things of a kind that
---happen again between the same ones, in the same system and year, are one entry with a number, so
---the record grows with what happened and not with how long it took. Every entry of the running game
---has the time it was written at (`stamp`). Plain data in, plain data out.
---@class HistoryLiveEntries
local LiveEntries = {}

---@param a integer[]
---@param b integer[]
---@return boolean
local function same(a, b)
    return a[1] == b[1] and a[2] == b[2]
end

---Whether an entry takes no more: the fight it tells of has a name of its own (`CivEvent.legend`) and is over.
---@param model CivModel
---@param event CivEvent
---@return boolean
local function closed(model, event)
    if not event.legend then return false end
    local legend = model.legends and model.legends[event.legend]
    if legend and legend.open then return false end
    for _, fight in ipairs(model.fights or {}) do
        if fight.event == event.id then return false end
    end
    return true
end

---This year's entry of a kind that more of the same goes to, or nil.
---@param model CivModel
---@param kind string A `CivModel.Kind`
---@param fields { actors: integer[], place: integer, outcome: string|nil, who: string|nil }
---@return CivEvent|nil
function LiveEntries.find(model, kind, fields)
    local events, year = model.events, math.floor(model.year)
    for i = #events, 1, -1 do
        local e = events[i]
        if math.floor(e.year) < year then return nil end
        if e.kind == kind and e.place == fields.place and e.outcome == fields.outcome and e.who == fields.who
            and same(e.actors, fields.actors) and not closed(model, e) then
            return e
        end
    end
    return nil
end

---Adds to this year's entry for the same ones in the same system, or writes a new one.
---@param model CivModel
---@param kind string A `CivModel.Kind`
---@param fields { actors: integer[], place: integer, magnitude: number, outcome: string|nil, who: string|nil, lost: number[]|nil }
---@param opts { played: number|nil, on: boolean|nil, known: CivEvent|nil }|nil `on`: it goes on with what the
---entry told last, so it is not another time; `known`: the entry, when it was looked up already
---@return integer id
function LiveEntries.add(model, kind, fields, opts)
    opts = opts or {}
    local known = opts.known or LiveEntries.find(model, kind, fields)
    if not known then
        local id = model:record(kind, fields)
        model.events[id].played = opts.played
        return id
    end
    known.magnitude = known.magnitude + fields.magnitude
    for i, lost in ipairs(fields.lost or {}) do
        known.lost = known.lost or {}
        known.lost[i] = (known.lost[i] or 0) + lost
    end
    if not opts.on then known.times = (known.times or 1) + 1 end
    known.grew = opts.played
    return known.id
end

---A battle's losses in a tick. Few of them make no entry, but count in one there is.
---@param model CivModel
---@param battle { system: integer, sides: integer[], lost: number[] }
---@param least number Ships lost that make an entry
---@param played number|nil
---@return integer|nil id
function LiveEntries.battle(model, battle, least, played)
    local fields = { actors = { battle.sides[1], battle.sides[2] }, place = battle.system,
        magnitude = battle.lost[1] + battle.lost[2], lost = { battle.lost[1], battle.lost[2] } }
    local known = LiveEntries.find(model, CivModel.Kind.Battle, fields)
    if not known and fields.magnitude < least then return nil end
    return LiveEntries.add(model, CivModel.Kind.Battle, fields,
        { played = played, known = known, on = LiveLegends.underWay(model, battle) ~= nil })
end

-- The kinds that are about their second faction: the one attacked, the one who sued for peace.
local OF_SECOND = { [CivModel.Kind.WarDeclared] = true, [CivModel.Kind.Treaty] = true }

---The capital of a faction, or nil for one that holds nothing.
---@param model CivModel
---@param id integer|nil
---@return integer|nil
local function capitalOf(model, id)
    local _, owned = model:territory()
    local held = id and owned[id]
    if not held then return nil end
    for _, s in ipairs(held) do
        if s.capital then return s.id end
    end
    return held[1].id
end

---Marks the entries after `from` as the running game's: when they were written, and for one that happened in no
---one system the system it is about (`CivEvent.near`), the capital of the faction concerned, or for one
---that holds nothing any more where what led to it happened.
---@param model CivModel
---@param from integer
---@param played number|nil Seconds of play
function LiveEntries.stamp(model, from, played)
    for id = from + 1, #model.events do
        local e = model.events[id]
        e.played = e.played or played
        if not e.place and not e.near and #e.actors > 0 then
            local first, second = e.actors[1], e.actors[2]
            if OF_SECOND[e.kind] then first, second = second, first end
            local cause = e.cause and model.events[e.cause]
            e.near = capitalOf(model, first) or cause and (cause.place or cause.near) or capitalOf(model, second)
        end
    end
end

return LiveEntries
