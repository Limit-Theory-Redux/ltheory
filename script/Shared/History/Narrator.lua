-- Design: doc/script/history.md

---Tells a history's events (`CivEvent`) when they are shown: the history keeps data, and text is made
---only here, from a template per kind. Plain data in, a line out, deterministic.
---@class HistoryNarrator
local Narrator = {}

---@param model CivModel
---@param id integer|nil
---@return string
local function factionName(model, id)
    local faction = id and model.factions[id]
    return faction and faction.name or "the unclaimed"
end

---@param model CivModel
---@param id integer|nil
---@return string
local function systemName(model, id)
    local system = id and model.systems[id]
    return system and (system.name or ("system " .. system.id)) or "the void"
end

local TITLES = { founder = "", ruler = "", admiral = "Admiral ", scientist = "", rebel = "" }

---@param model CivModel
---@param id integer|nil A figure's id
---@return string
local function figureName(model, id)
    local f = id and model.figures[id]
    if not f then return "someone" end
    return (TITLES[f.role] or "") .. f.given .. " " .. f.family
end

-- A template per kind: a function of the model and the event, to a line.
local TEMPLATES = {
    founding = function(m, e)
        return string.format("%s founds %s", figureName(m, e.figures[1]), factionName(m, e.actors[1]))
    end,
    colony = function(m, e) return string.format("%s settles %s", factionName(m, e.actors[1]), systemName(m, e.place)) end,
    firstContact = function(m, e)
        return string.format("%s and %s meet for the first time", factionName(m, e.actors[1]), factionName(m, e.actors[2]))
    end,
    warDeclared = function(m, e)
        return string.format("%s, under %s, goes to war with %s", factionName(m, e.actors[1]), figureName(m, e.figures[1]),
            factionName(m, e.actors[2]))
    end,
    warEnded = function(m, e)
        return string.format("the war between %s and %s ends with %s gone", factionName(m, e.actors[1]),
            factionName(m, e.actors[2]), factionName(m, e.actors[2]))
    end,
    treaty = function(m, e)
        return string.format("%s and %s sign a treaty", factionName(m, e.actors[1]), factionName(m, e.actors[2]))
    end,
    conquest = function(m, e)
        local what = e.outcome == "capital" and "the capital " or ""
        return string.format("%s takes %s%s from %s for %s", figureName(m, e.figures[1]), what, systemName(m, e.place),
            factionName(m, e.actors[2]), factionName(m, e.actors[1]))
    end,
    schism = function(m, e)
        return string.format("%s leads %s away from %s at %s", figureName(m, e.figures[1]), factionName(m, e.actors[1]),
            factionName(m, e.actors[2]), systemName(m, e.place))
    end,
    collapse = function(m, e) return string.format("%s collapses", factionName(m, e.actors[1])) end,
    extinction = function(m, e) return string.format("%s is no more", factionName(m, e.actors[1])) end,
    discovery = function(m, e)
        return string.format("%s's discoveries bring %s into its %s", figureName(m, e.figures[1]), factionName(m, e.actors[1]),
            e.outcome or "next era")
    end,
    succession = function(m, e)
        local how = e.outcome == "heir" and "heir of" or "successor to"
        return string.format("%s, %s %s, rules %s", figureName(m, e.figures[1]), how, figureName(m, e.figures[2]),
            factionName(m, e.actors[1]))
    end,
    coup = function(m, e)
        return string.format("%s seizes %s after %s", figureName(m, e.figures[1]), factionName(m, e.actors[1]),
            figureName(m, e.figures[2]))
    end,
    assassination = function(m, e)
        return string.format("%s of %s is murdered; %s's hand is suspected", figureName(m, e.figures[1]),
            factionName(m, e.actors[1]), figureName(m, e.figures[2]))
    end,
    plague = function(m, e) return string.format("plague strikes %s", systemName(m, e.place)) end,
}

---The event as a line: "Year 1243: Faction 3 goes to war with Faction 7".
---@param model CivModel
---@param event CivEvent
---@return string
function Narrator.line(model, event)
    local template = TEMPLATES[event.kind]
    local text = template and template(model, event) or event.kind
    return string.format("Year %d: %s", event.year, text:sub(1, 1):upper() .. text:sub(2))
end

return Narrator
