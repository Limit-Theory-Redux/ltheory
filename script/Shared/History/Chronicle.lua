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

---A system's events, newest first: at most `limit` (all with nil).
---@param model CivModel
---@param systemId integer
---@param limit integer|nil
---@return CivEvent[]
function Chronicle.events(model, systemId, limit)
    local list = index(model)[systemId]
    local out = {}
    if not list then return out end
    for i = #list, 1, -1 do
        out[#out + 1] = model.events[list[i]]
        if limit and #out >= limit then break end
    end
    return out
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
