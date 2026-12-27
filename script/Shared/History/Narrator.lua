local Reasons = require("Shared.History.Reasons")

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

---Why a war is fought, as it ends its line; an old one's good, or nothing for one without a reason.
---@param m CivModel
---@param e CivEvent
---@param us integer|nil The realm that tells it
---@return string
local function forWhat(m, e, us)
    if e.why then return Reasons.phrase(m, e, us) end
    return e.outcome and " over " .. e.outcome or ""
end

---@param n integer
---@return string
local function stations(n) return n > 1 and string.format("%d stations", n) or "a station" end

-- A template per kind: a function of the model and the event, to a line.
local TEMPLATES = {
    founding = function(m, e)
        return string.format("%s founds %s", figureName(m, e.figures[1]), factionName(m, e.actors[1]))
    end,
    colony = function(m, e)
        if e.outcome == "world" then
            return string.format("%s founds a colony on a world of %s", factionName(m, e.actors[1]),
                systemName(m, e.place))
        end
        return string.format("%s settles %s", factionName(m, e.actors[1]), systemName(m, e.place))
    end,
    firstContact = function(m, e)
        return string.format("%s and %s meet for the first time", factionName(m, e.actors[1]), factionName(m, e.actors[2]))
    end,
    warDeclared = function(m, e)
        return string.format("%s, under %s, goes to war with %s%s", factionName(m, e.actors[1]), figureName(m, e.figures[1]),
            factionName(m, e.actors[2]), forWhat(m, e))
    end,
    warEnded = function(m, e)
        return string.format("the war between %s and %s ends with %s gone", factionName(m, e.actors[1]),
            factionName(m, e.actors[2]), factionName(m, e.actors[2]))
    end,
    treaty = function(m, e)
        if e.outcome == "terms" then
            return string.format("%s dictates terms to %s", factionName(m, e.actors[1]), factionName(m, e.actors[2]))
        end
        return string.format("%s and %s sign a treaty", factionName(m, e.actors[1]), factionName(m, e.actors[2]))
    end,
    accord = function(m, e)
        local a, b = factionName(m, e.actors[1]), factionName(m, e.actors[2])
        if e.outcome == "truce" then return string.format("%s and %s agree on a truce", a, b) end
        if e.outcome == "trade" then return string.format("%s and %s give each other trade rights", a, b) end
        if e.outcome == "truce broken" then return string.format("%s breaks its truce with %s", a, b) end
        if e.outcome == "trade broken" then return string.format("%s breaks its word to %s on trade", a, b) end
        if e.outcome == "trade refused" then return string.format("%s turns down trade rights with %s", a, b) end
        if e.outcome == "truce refused" then return string.format("%s turns down a truce with %s", a, b) end
        return string.format("%s ends its trade rights with %s", a, b)
    end,
    conquest = function(m, e)
        local what = e.outcome == "capital" and "the capital " or ""
        return string.format("%s takes %s%s from %s for %s", figureName(m, e.figures[1]), what, systemName(m, e.place),
            factionName(m, e.actors[2]), factionName(m, e.actors[1]))
    end,
    foothold = function(m, e)
        return string.format("%s founds a station in %s's %s", factionName(m, e.actors[1]), factionName(m, e.actors[2]),
            systemName(m, e.place))
    end,
    raid = function(m, e)
        return string.format("%s raids the stations of %s at %s", factionName(m, e.actors[1]), factionName(m, e.actors[2]),
            systemName(m, e.place))
    end,
    seizure = function(m, e)
        return string.format("%s seizes the stations of %s at %s for %s", figureName(m, e.figures[1]),
            factionName(m, e.actors[2]), systemName(m, e.place), factionName(m, e.actors[1]))
    end,
    allegiance = function(m, e)
        if e.outcome == "joined" then
            return string.format("%s joins %s in its war on %s", factionName(m, e.actors[1]),
                factionName(m, e.actors[2]), factionName(m, e.actors[3]))
        elseif e.outcome == "defected" then
            return string.format("%s goes over from %s to %s, its enemy", factionName(m, e.actors[1]),
                factionName(m, e.actors[2]), factionName(m, e.actors[3]))
        elseif e.outcome == "switched" then
            return string.format("%s forsakes %s and swears to %s", factionName(m, e.actors[1]),
                factionName(m, e.actors[2]), factionName(m, e.actors[3]))
        elseif e.outcome == "absorbed" then
            return string.format("%s swears to %s", factionName(m, e.actors[1]), factionName(m, e.actors[2]))
        end
        return string.format("%s declares itself free of %s", factionName(m, e.actors[1]), factionName(m, e.actors[2]))
    end,
    dominance = function(m, e)
        if e.outcome == "rise" then
            return string.format("%s rises over its liege %s at %s", factionName(m, e.actors[1]),
                factionName(m, e.actors[2]), systemName(m, e.place))
        end
        return string.format("%s comes to rule %s in place of %s", factionName(m, e.actors[1]), systemName(m, e.place),
            factionName(m, e.actors[2]))
    end,
    charter = function(m, e)
        if e.outcome == "far" then
            return string.format("%s settles far-off %s, which governs itself as %s, sworn to it",
                factionName(m, e.actors[2]), systemName(m, e.place), factionName(m, e.actors[1]))
        end
        if e.outcome == "cutOff" then
            return string.format("a wormhole closes behind settlers of %s, who are left at %s and call themselves %s",
                factionName(m, e.actors[2]), systemName(m, e.place), factionName(m, e.actors[1]))
        end
        return string.format("%s charters %s at %s, sworn to it", factionName(m, e.actors[2]),
            factionName(m, e.actors[1]), systemName(m, e.place))
    end,
    schism = function(m, e)
        if e.outcome == "loyal" then
            return string.format("%s's people at %s found %s, still sworn to it", factionName(m, e.actors[2]),
                systemName(m, e.place), factionName(m, e.actors[1]))
        elseif e.outcome == "sworn" then
            return string.format("%s's people at %s break away as %s and swear to %s", factionName(m, e.actors[2]),
                systemName(m, e.place), factionName(m, e.actors[1]), factionName(m, e.actors[3]))
        end
        if e.outcome == "vassal" then
            return string.format("%s leads %s at %s to rule itself, still sworn to %s", figureName(m, e.figures[1]),
                factionName(m, e.actors[1]), systemName(m, e.place), factionName(m, e.actors[2]))
        end
        if e.outcome == "branch" then
            return string.format("%s's people at %s break away as %s", factionName(m, e.actors[2]), systemName(m, e.place),
                factionName(m, e.actors[1]))
        end
        return string.format("%s leads %s away from %s at %s", figureName(m, e.figures[1]), factionName(m, e.actors[1]),
            factionName(m, e.actors[2]), systemName(m, e.place))
    end,
    collapse = function(m, e)
        if e.outcome == "capital" then return string.format("with its capital lost, %s falls apart", factionName(m, e.actors[1])) end
        return string.format("%s collapses", factionName(m, e.actors[1]))
    end,
    extinction = function(m, e) return string.format("%s is no more", factionName(m, e.actors[1])) end,
    discovery = function(m, e)
        if e.outcome == "wormhole" then
            return string.format("%s studies the wormhole at %s and learns how gates are made",
                factionName(m, e.actors[1]), systemName(m, e.place))
        end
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
    fallen = function(m, e)
        if e.outcome == "leader" then
            return string.format("%s of %s is killed at the fall of %s", figureName(m, e.figures[1]),
                factionName(m, e.actors[1]), systemName(m, e.place))
        end
        return string.format("%s of %s falls at %s", figureName(m, e.figures[1]), factionName(m, e.actors[1]),
            systemName(m, e.place))
    end,
    plague = function(m, e) return string.format("plague strikes %s", systemName(m, e.place)) end,
    -- Written by the live game (`Modules/Strategy`).
    battle = function(m, e)
        local lost = math.floor((e.magnitude or 0) + 0.5)
        if e.actors[2] then
            local often = (e.times or 1) > 1 and string.format(" %d times", e.times) or ""
            return string.format("%s and %s fight%s at %s; %d ships are lost", factionName(m, e.actors[1]),
                factionName(m, e.actors[2]), often, systemName(m, e.place), lost)
        end
        return string.format("%s loses %d ships at %s", factionName(m, e.actors[1]), lost, systemName(m, e.place))
    end,
    stationLost = function(m, e)
        local n = math.floor((e.magnitude or 1) + 0.5)
        if e.actors[2] then
            return string.format("%s destroys %s of %s at %s", factionName(m, e.actors[2]), stations(n),
                factionName(m, e.actors[1]), systemName(m, e.place))
        end
        return string.format("%s of %s %s destroyed at %s", stations(n), factionName(m, e.actors[1]),
            n > 1 and "are" or "is", systemName(m, e.place))
    end,
    deed = function(m, e)
        local who = e.who or "a lone captain"
        local n = math.floor((e.magnitude or 1) + 0.5)
        if e.outcome == "built" then
            return string.format("%s builds a station at %s%s", who, systemName(m, e.place),
                e.actors[1] and ", in the space of " .. factionName(m, e.actors[1]) or "")
        elseif e.outcome == "lost" then
            if e.actors[1] then
                return string.format("%s destroys a station of %s at %s", factionName(m, e.actors[1]), who,
                    systemName(m, e.place))
            end
            return string.format("a station of %s is destroyed at %s", who, systemName(m, e.place))
        end
        if e.outcome == "died" then
            return string.format("%s dies at %s%s", who, systemName(m, e.place),
                e.actors[1] and ", killed by " .. factionName(m, e.actors[1]) or "")
        end
        if e.outcome == "raiders" then
            return string.format("%s fights raiders at %s%s; %d ships are lost", who, systemName(m, e.place),
                e.actors[1] and ", with " .. factionName(m, e.actors[1]) .. " in the fight" or "", n)
        elseif e.outcome == "fight" then
            return string.format("%s takes part in a fight at %s in which %s%s; %d ships are lost in all", who,
                systemName(m, e.place), e.actors[1] and factionName(m, e.actors[1]) .. " loses most" or "many are lost",
                e.actors[2] and ", before " .. factionName(m, e.actors[2]) or "", n)
        end
        if e.outcome == "station" then
            return string.format("%s destroys %s of %s at %s", who, stations(n), factionName(m, e.actors[1]),
                systemName(m, e.place))
        end
        return string.format("%s destroys %d %s of %s at %s", who, n, n == 1 and "ship" or "ships",
            factionName(m, e.actors[1]), systemName(m, e.place))
    end,
    goodDeed = function(m, e)
        local who, place = e.who or "a lone captain", systemName(m, e.place)
        local site = e.site or "a station"
        if e.outcome == "saved" then return string.format("%s drives raiders off %s at %s", who, site, place) end
        if e.outcome == "relief" then
            return string.format("%s brings %s at %s the %s it had run out of", who, site, place, e.good or "goods")
        end
        return string.format("%s follows an old trail to its end at %s%s", who, place,
            e.site and ", and finds " .. e.site:gsub("^The ", "the ") or "")
    end,
    lawless = function(m, e)
        if e.actors[1] then
            return string.format("%s falls into lawlessness, and %s cannot keep its lanes", systemName(m, e.place),
                factionName(m, e.actors[1]))
        end
        return string.format("%s falls into lawlessness", systemName(m, e.place))
    end,
    cleared = function(m, e)
        local years = tonumber(e.outcome)
        local after = years and years >= 1 and string.format(" after %d %s", years, years == 1 and "year" or "years") or ""
        if e.actors[1] then
            return string.format("%s clears the pirates from %s%s", factionName(m, e.actors[1]), systemName(m, e.place), after)
        end
        return string.format("the pirates leave %s%s", systemName(m, e.place), after)
    end,
    haven = function(m, e)
        if e.outcome == "realm" then
            return string.format("the pirates of %s become %s", systemName(m, e.place), factionName(m, e.actors[1]))
        elseif e.outcome == "fell" then
            if e.actors[1] then
                return string.format("%s breaks the pirate haven at %s", factionName(m, e.actors[1]), systemName(m, e.place))
            end
            return string.format("the pirate haven at %s is abandoned", systemName(m, e.place))
        end
        return string.format("pirates make a haven of %s", systemName(m, e.place))
    end,
}

-- How a side tells the kinds it took part in: the teller is the first actor (`us`) or the second
-- (`them`, told from the other side). Missing ones fall back to the neutral template.
local TOLD = {
    conquest = {
        us = function(m, e) return string.format("%s wins %s from %s", figureName(m, e.figures[1]), systemName(m, e.place), factionName(m, e.actors[2])) end,
        them = function(m, e) return string.format("%s falls to %s", systemName(m, e.place), factionName(m, e.actors[1])) end,
    },
    warDeclared = {
        us = function(m, e)
            return string.format("%s leads us to war against %s%s", figureName(m, e.figures[1]),
                factionName(m, e.actors[2]), forWhat(m, e, e.actors[1]))
        end,
        them = function(m, e)
            return string.format("%s attacks us%s", factionName(m, e.actors[1]), forWhat(m, e, e.actors[2]))
        end,
    },
    schism = {
        us = function(m, e)
            if e.outcome == "loyal" or e.outcome == "vassal" then
                return string.format("%s founds us at %s, sworn to %s", figureName(m, e.figures[1]),
                    systemName(m, e.place), factionName(m, e.actors[2]))
            end
            return string.format("%s frees %s from %s", figureName(m, e.figures[1]), systemName(m, e.place),
                factionName(m, e.actors[2]))
        end,
        them = function(m, e)
            if e.outcome == "loyal" or e.outcome == "vassal" then
                return string.format("our people at %s found %s, sworn to us", systemName(m, e.place),
                    factionName(m, e.actors[1]))
            end
            return string.format("traitors under %s take %s from us", figureName(m, e.figures[1]),
                systemName(m, e.place))
        end,
    },
    allegiance = {
        us = function(m, e)
            if e.outcome == "joined" then
                return string.format("we stand with %s against %s", factionName(m, e.actors[2]),
                    factionName(m, e.actors[3]))
            elseif e.outcome == "defected" then
                return string.format("we go over to %s in its war on %s", factionName(m, e.actors[3]),
                    factionName(m, e.actors[2]))
            elseif e.outcome == "switched" then
                return string.format("we forsake %s for %s", factionName(m, e.actors[2]), factionName(m, e.actors[3]))
            elseif e.outcome == "absorbed" then
                return string.format("we swear to %s", factionName(m, e.actors[2]))
            end
            return string.format("%s frees us from %s", figureName(m, e.figures[1]), factionName(m, e.actors[2]))
        end,
        them = function(m, e)
            -- Told to its liege or to the enemy alike.
            if e.outcome == "joined" then
                return string.format("%s joins %s in its war on %s", factionName(m, e.actors[1]),
                    factionName(m, e.actors[2]), factionName(m, e.actors[3]))
            elseif e.outcome == "defected" then
                return string.format("%s goes over from %s to %s", factionName(m, e.actors[1]),
                    factionName(m, e.actors[2]), factionName(m, e.actors[3]))
            elseif e.outcome == "switched" then
                return string.format("%s forsakes us for %s", factionName(m, e.actors[1]), factionName(m, e.actors[3]))
            elseif e.outcome == "absorbed" then
                return string.format("%s swears to us", factionName(m, e.actors[1]))
            end
            return string.format("%s breaks from us", factionName(m, e.actors[1]))
        end,
    },
    charter = {
        us = function(m, e)
            return string.format("%s charters us at %s", factionName(m, e.actors[2]), systemName(m, e.place))
        end,
        them = function(m, e)
            return string.format("we charter %s at %s", factionName(m, e.actors[1]), systemName(m, e.place))
        end,
    },
    raid = {
        us = function(m, e) return string.format("our ships raid %s at %s", factionName(m, e.actors[2]), systemName(m, e.place)) end,
        them = function(m, e) return string.format("%s raids our stations at %s", factionName(m, e.actors[1]), systemName(m, e.place)) end,
    },
    seizure = {
        us = function(m, e) return string.format("%s drives %s out of %s", figureName(m, e.figures[1]), factionName(m, e.actors[2]), systemName(m, e.place)) end,
        them = function(m, e) return string.format("we are driven out of %s by %s", systemName(m, e.place), factionName(m, e.actors[1])) end,
    },
    treaty = {
        us = function(m, e)
            return string.format("peace is made with %s%s", factionName(m, e.actors[2]),
                Reasons.phrase(m, e, e.actors[1]))
        end,
        them = function(m, e)
            return string.format("peace is made with %s%s", factionName(m, e.actors[1]),
                Reasons.phrase(m, e, e.actors[2]))
        end,
    },
}

-- How each voice frames a line: plain annals, grand, terse.
local VOICES = {
    annals = function(year, text) return string.format("In the year %d, %s.", math.floor(year), text) end,
    grand = function(year, text) return string.format("Year %d. Let it be remembered: %s!", math.floor(year), text) end,
    terse = function(year, text) return string.format("%d: %s.", math.floor(year), text) end,
}

-- The kinds whose line ends with its reason when nobody's side is taken.
local WITH_REASON = { treaty = true, allegiance = true, schism = true, coup = true, accord = true }

local function capitalise(text) return text:sub(1, 1):upper() .. text:sub(2) end

---A faction, a system and a figure (with their title) as lines name them.
Narrator.factionName, Narrator.systemName, Narrator.figureName = factionName, systemName, figureName

---The event as a line: "Year 1243: the Varn Compact goes to war with the Ithuan League". Told by
---`teller` (a faction id), it is in that faction's voice, and from its side when it took part.
---@param model CivModel
---@param event CivEvent
---@param teller integer|nil
---@return string
function Narrator.line(model, event, teller)
    local text
    local told = teller and TOLD[event.kind]
    if told and event.actors[1] == teller then
        text = told.us(model, event)
    elseif told and event.actors[2] == teller then
        text = told.them(model, event)
    else
        local template = TEMPLATES[event.kind]
        text = template and template(model, event) or event.kind
        if WITH_REASON[event.kind] then text = text .. Reasons.phrase(model, event) end
    end
    local faction = teller and model.factions[teller]
    local voice = faction and faction.culture and VOICES[faction.culture.voice]
    if voice then return voice(event.year, text) end
    return string.format("Year %d: %s", math.floor(event.year), capitalise(text))
end

---A time a system was lawless (`Chronicle.lawlessEras`): "Fell to raiders in 1840, cleared by the Vuweis
---in 1910".
---@param model CivModel
---@param era { from: number, to: number|nil, by: integer|nil }
---@return string
function Narrator.era(model, era)
    local text = string.format("Fell to raiders in %d", math.floor(era.from))
    if not era.to then return text .. ", lawless since" end
    if not era.by then return string.format("%s, quiet again in %d", text, math.floor(era.to)) end
    return string.format("%s, cleared by %s in %d", text, factionName(model, era.by), math.floor(era.to))
end

return Narrator
