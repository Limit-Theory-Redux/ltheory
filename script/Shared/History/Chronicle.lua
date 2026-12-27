local Narrator = require("Shared.History.Narrator")

-- Design: doc/script/history.md ("The chronicle")

---A system's chronicle: the history's events that took place in it (`CivEvent.place`), the simulated
---past and what the live game wrote into the history since (battles, stations lost, the player's
---deeds), told by `Narrator` only when read. The index is built from the events and kept up as they
---grow: it holds event ids, never text.
---@class HistoryChronicle
local Chronicle = {}

---The index of a model's events by system, brought up to its last event.
---@param model CivModel
---@return table<integer, integer[]>
local function index(model)
    local idx = model.chronicle
    if not idx or idx.upTo > #model.events then
        idx = { upTo = 0, at = {} }
        model.chronicle = idx
    end
    local events, at = model.events, idx.at
    for id = idx.upTo + 1, #events do
        local place = events[id].place
        if place then
            local list = at[place]
            if not list then
                list = {}
                at[place] = list
            end
            list[#list + 1] = id
        end
    end
    idx.upTo = #events
    return at
end

-- The event kinds a system's lawless eras are told from (`lawlessEras`).
Chronicle.LAWLESS = { lawless = true, cleared = true }

---A system's events, newest first: at most `limit` (all with nil), leaving out the kinds in `without`.
---@param model CivModel
---@param systemId integer
---@param limit integer|nil
---@param without table<string, boolean>|nil
---@return CivEvent[]
function Chronicle.events(model, systemId, limit, without)
    local list = index(model)[systemId]
    local out = {}
    if not list then return out end
    for i = #list, 1, -1 do
        local e = model.events[list[i]]
        if not without or not without[e.kind] then
            out[#out + 1] = e
            if limit and #out >= limit then break end
        end
    end
    return out
end

---The times a system was lawless, newest first, at most `limit`.
---@param model CivModel
---@param systemId integer
---@param limit integer|nil
---@return { from: number, to: number|nil, by: integer|nil }[] eras The year each began and ended (nil: it
---goes on) and the faction that cleared it (nil: none did)
function Chronicle.lawlessEras(model, systemId, limit)
    local eras, ended = {}, nil
    local list = index(model)[systemId] or {}
    for i = #list, 1, -1 do
        local e = model.events[list[i]]
        if e.kind == model.Kind.Cleared then
            ended = e
        elseif e.kind == model.Kind.Lawless then
            eras[#eras + 1] = { from = e.year, to = ended and ended.year, by = ended and ended.actors[1] }
            ended = nil
            if limit and #eras >= limit then break end
        end
    end
    return eras
end

---A system's chronicle as lines, newest first ("Year 1243: the Varn Compact settles Tudruk"), at most
---`limit`, told by `teller` (a faction id: in its voice) or plainly.
---@param model CivModel
---@param systemId integer
---@param limit integer|nil
---@param teller integer|nil
---@return string[]
function Chronicle.lines(model, systemId, limit, teller)
    local lines = {}
    for _, e in ipairs(Chronicle.events(model, systemId, limit)) do lines[#lines + 1] = Narrator.line(model, e, teller) end
    return lines
end

---How many events took place in a system.
---@param model CivModel
---@param systemId integer
---@return integer
function Chronicle.count(model, systemId)
    local list = index(model)[systemId]
    return list and #list or 0
end

return Chronicle
