local MapMode = require("Modules.Map.MapMode")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local Atlas = require("Modules.Discovery.Managers.Atlas")

-- How far the player has explored each system (`Atlas`): unvisited dim, visited brightening with its
-- progress, charted amber, surveyed gold. Every known system carries its exploration ring at full
-- strength (`exploration`): an empty track unvisited, an arc as far as explored, dashed charted,
-- whole surveyed. In the player's system, the bodies the player has yet to survey stand out.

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
