local LocalHistory = require("Shared.History.LocalHistory")

---Checks that a system's story (`LocalHistory.of`) is what the history has: the holder and since when, the
---neighbours and their wars, the events and the place to find, and that its text has all its words.
---@param model CivModel
---@param frames table[]
---@param story LocalStory
---@param check fun(ok: boolean, what: string, ...: any)
---@return string[] lines The story's text
return function(model, frames, story, check)
    local system, holder = model.systems[story.system], story.holder
    local lines = {}
    local function tell(text)
        if not text then return end
        check(not text:find("nil") and not text:find("  "), "a line has all its words (%s)", text)
        lines[#lines + 1] = text
    end
    tell(LocalHistory.homeText(model, story))
    check((holder and holder.faction) == system.owner, "it names who holds the system")
    if holder then
        check(holder.since >= 0 and holder.since <= model.year and holder.before ~= holder.faction,
            "the holder came at a year of the history, after another")
        -- No frame since then has another holder.
        local always, was = true, 0
        for _, frame in ipairs(frames) do
            if frame.year > holder.since and frame.owners[system.id] ~= holder.faction then
                always, was = false, frame.year
            end
        end
        check(always, "the holder held it all the time since %d (not in %d)", holder.since, was)
        tell(LocalHistory.factionName(model, holder.faction) .. " " .. LocalHistory.holderText(model, holder))
    end
    if #story.neighbours > 0 then tell(LocalHistory.neighboursText(model, story)) end
    local seen = {}
    for _, n in ipairs(story.neighbours) do
        check(model.factions[n.faction].alive and not seen[n.faction] and not (holder and n.faction == holder.faction),
            "a neighbour is alive, not the holder, and named once")
        seen[n.faction] = true
        check((n.war ~= nil) == (holder ~= nil and model:atWar(holder.faction, n.faction)),
            "a neighbour is at war with the holder when the history has them so")
        tell(LocalHistory.factionName(model, n.faction) .. " " .. (LocalHistory.neighbourText(model, story, n) or ""))
    end
    for i, e in ipairs(story.events) do
        check(model.events[e.event.id] == e.event and (not e.place or story.hops[e.place] ~= nil),
            "an event is the history's, in reach")
        check(i == 1 or story.events[i - 1].event.year >= e.event.year, "the events are told newest first")
        check(not (holder and holder.event == e.event.id), "no event tells what the holder's line does")
        tell(math.floor(e.event.year) .. " " .. LocalHistory.eventText(model, e.event))
    end
    if story.place then
        check(story.hops[story.place.system] ~= nil, "the place to find is in reach")
        tell(LocalHistory.placeText(model, story.place))
    end
    return lines
end
