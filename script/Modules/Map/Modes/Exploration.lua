local MapMode = require("Modules.Map.MapMode")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")

-- How far the player has explored each system (`Atlas`): unvisited dim, visited brightening with its
-- progress, charted amber, surveyed gold. Every known system carries its exploration ring at full
-- strength (`exploration`): an empty track unvisited, an arc as far as explored, dashed charted,
-- whole surveyed. In the player's system, the bodies the player has yet to survey stand out, each
-- ringed by a dashed circle to go and survey; a signal only detected shows the circle where it may
-- be; what the player surveys now is ringed bright, pulsing with its progress.

-- The system's things by what the player knows: colours of the rings and the legend.
local THINGS = {
    surveyed = { 1.0, 0.84, 0.42, "Surveyed" },
    located = { 0.4, 0.88, 1.0, "To survey" },
    detected = { 0.72, 0.55, 1.0, "Unknown signal" },
}

---What the player knows of an entry: "surveyed", "located" or "detected"; nil for what is not a
---thing to explore (the player's ship, its own assets, gates, rocks, wrecks and cargo).
local function knowledgeOf(entry)
    if entry.kind == "player" or entry.kind == "gate" or entry.own or entry.kind == "ship" then return nil end
    if entry.kind == "asteroid" or entry.kind == "wreck" or entry.kind == "cargo" then return nil end
    local level = entry.knownLevel or DiscoveryDefs.Level.Mapped
    if level >= DiscoveryDefs.Level.Surveyed then return "surveyed" end
    if level >= DiscoveryDefs.Level.Located then return "located" end
    return "detected"
end

local STATE = {
    unvisited = { 0.5, 0.56, 0.68 },
    charted = { 1.0, 0.72, 0.3 },
    visited = { 0.4, 0.88, 1.0 },
    surveyed = { 1.0, 0.84, 0.42 },
}
local ORDER = { "unvisited", "charted", "visited", "surveyed" }
local LABEL = { unvisited = "Unexplored", charted = "Charted", visited = "Exploring", surveyed = "Surveyed" }

---The legend's key of system `id`: unvisited, charted (unvisited, a chart owned), visited (scanned or
---not, not yet surveyed) or surveyed.
local function keyOf(id)
    local state, charted = Atlas:stateOf(id)
    if state == "unvisited" then return charted and "charted" or "unvisited" end
    if state == "surveyed" then return "surveyed" end
    return "visited"
end

return MapMode {
    name = "Exploration",
    hint = "How far each system is explored: visited, scanned, charted and surveyed",
    exploration = true,
    system = function(_, id, out)
        if not Knowledge:enabled() then
            out.r, out.g, out.b, out.a = STATE.surveyed[1], STATE.surveyed[2], STATE.surveyed[3], 0.7
            return
        end
        local key = keyOf(id)
        local c = STATE[key]
        out.r, out.g, out.b = c[1], c[2], c[3]
        if key == "unvisited" then
            out.a, out.size = 0.45, 0.8
        elseif key == "visited" then
            local p = Atlas:progressOf(id) or 0
            out.a, out.size, out.haze = 0.65 + 0.35 * p, 0.95 + 0.2 * p, 0.1 + 0.2 * p
        else
            out.a, out.size, out.haze = 0.95, 1.05, 0.2
        end
    end,
    link = function(_, _, out)
        out.r, out.g, out.b, out.a = 0.32, 0.4, 0.55, 0.22
    end,
    body = function(_, entry, out)
        if not Knowledge:enabled() or not entry.entity then return end
        local level = Knowledge:entityLevel(entry.entity)
        if level >= DiscoveryDefs.Level.Surveyed then
            out.a = out.a * 0.5
        end
    end,
    bodyMatches = function(_, entry, key)
        return knowledgeOf(entry) == key
    end,
    zones = function(view, add)
        if not Knowledge:enabled() then return end
        for _, e in ipairs(view.entries or {}) do
            if knowledgeOf(e) == "located" then
                local c = THINGS.located
                add({ at = e, px = 16, color = { c[1], c[2], c[3], 0.85 }, width = 1.4, dash = 7, flow = 10, key = "located" })
            end
        end
        -- Discovery's marks: a detected thing's circle of where it may be.
        local DiscoveryRenderSystem = require("Modules.UI.Systems.DiscoveryRenderSystem")
        for _, mark in ipairs(DiscoveryRenderSystem.marks()) do
            local c = mark.fuzz and THINGS.detected or THINGS.located
            if mark.fuzz and mark.fuzz.r > 0 then
                add({ at = mark.pos, radius = mark.fuzz.r, color = { c[1], c[2], c[3], 0.6 }, width = 1.2, dash = 5, flow = 6, key = "detected" })
            end
            add({ at = mark.pos, px = 11, color = { c[1], c[2], c[3], 0.8 }, width = 1.2, key = mark.fuzz and "detected" or "located" })
        end
        -- What the player surveys now: ringed bright, faster as it nears done.
        local DiscoverySystem = require("Modules.Discovery.Systems.DiscoverySystem")
        local thing, fraction = DiscoverySystem:surveyState()
        local at = thing and thing.entity and SystemMarks.where(thing.entity)
        if at then
            local c = THINGS.surveyed
            add({ at = at, px = 26, color = { c[1], c[2], c[3], 0.95 }, width = 2.2, dash = 10, flow = 20 + 60 * fraction, pulse = 0.5 })
        end
    end,
    systemLegend = function(view)
        local counts = SystemMarks.count(view, knowledgeOf)
        -- Signals are not entries: a detected one (or a located signal) is one of discovery's marks.
        if Knowledge:enabled() then
            local DiscoveryRenderSystem = require("Modules.UI.Systems.DiscoveryRenderSystem")
            for _, mark in ipairs(DiscoveryRenderSystem.marks()) do
                local key = mark.fuzz and "detected" or "located"
                counts[key] = (counts[key] or 0) + 1
            end
        end
        local list = {}
        for _, key in ipairs({ "located", "detected", "surveyed" }) do
            local c = THINGS[key]
            if counts[key] then list[#list + 1] = { c[1], c[2], c[3], c[4], key = key, count = counts[key] } end
        end
        local DiscoverySystem = require("Modules.Discovery.Systems.DiscoverySystem")
        local thing, fraction = DiscoverySystem:surveyState()
        if thing then
            local c = THINGS.surveyed
            list[#list + 1] = { c[1], c[2], c[3], string.format("Surveying · %d%%", math.floor(fraction * 100)) }
        end
        return list
    end,
    bodyInfo = function(_, entry)
        local known = knowledgeOf(entry)
        if not known or not Knowledge:enabled() then return nil end
        local level = entry.knownLevel or DiscoveryDefs.Level.Mapped
        local next = known == "located" and "Fly close and stay to survey" or (known == "detected" and "Aim the nose at it to resolve") or nil
        return {
            { "Known as", DiscoveryDefs.LevelNames[level] or "?", color = SystemMarks.rgb(THINGS[known]) },
            next and { "Next", next } or nil,
        }
    end,
    legend = function()
        local list = {}
        if not Knowledge:enabled() then return list end
        for _, key in ipairs(ORDER) do
            local c = STATE[key]
            list[#list + 1] = { c[1], c[2], c[3], LABEL[key], key = key }
        end
        return list
    end,
    matches = function(data, id, key)
        return data:known(id) and keyOf(id) == key
    end,
    info = function(_, id)
        if not Knowledge:enabled() then return { { "Explored", "everything is known" } } end
        local state, charted = Atlas:stateOf(id)
        local s = Atlas:systemOf(id)
        local lines = { { "Exploration", Atlas:tagOf(id) or "" } }
        if state ~= "unvisited" then
            local known, total = Atlas:countsOf(id)
            lines[#lines + 1] = { "Known", string.format("%d of %d", known, total) }
            lines[#lines + 1] = { "Visits", tostring(s and s.visits or 0) }
            lines[#lines + 1] = { "System scan", s and s.scanned and "done" or "not yet" }
        end
        lines[#lines + 1] = { "Star chart", charted and "owned" or "none" }
        return lines
    end,
}
