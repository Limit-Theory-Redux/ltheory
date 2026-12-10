local MapStyle = require("Modules.Map.MapStyle")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local NameComponent = require("Modules.Core.Components.NameComponent")

-- The game menu's Codex screen (`GameMenu`): what the player has found and learned (`Knowledge`). How
-- many things of each kind they know and how well (detected, located, surveyed, mapped), the galaxy's
-- systems they know, and their latest discoveries, the first ones marked. With discovery off
-- everything is known and the screen says so.

local CodexScreen = {}

local C, F = MapStyle.Color, MapStyle.Font
local Level = DiscoveryDefs.Level

-- The kinds of things, in the order listed, and their names.
local KINDS = { { "star", "Stars" }, { "planet", "Planets" }, { "moon", "Moons" }, { "station", "Stations" },
    { "zone", "Zones" }, { "signal", "Signals" }, { "field", "Ore fields" } }

local MAX_LATEST = 14

-- A thing's name of its kind, for one without a name of its own.
local KIND_NAMES = { star = "Star", planet = "Planet", moon = "Moon", station = "Station", zone = "Zone",
    signal = "Signal", field = "Ore field", system = "System" }

local function nameOf(space, key, record)
    if space == "entity" then
        local entity = Entity(key)
        local name = Registry:hasEntity(entity) and entity:get(NameComponent)
        local text = name and name:getName()
        -- An entity named only by its kind ("ZoneEntity") has no name of its own.
        if text and text ~= "" and not text:match("Entity$") then return text end
    end
    local kind = KIND_NAMES[record.what] or (record.what:gsub("^%l", string.upper))
    return space == "entity" and kind or string.format("%s %d", kind, key)
end

---@param overlay MapOverlay
function CodexScreen.draw(overlay, x, y, w, h)
    local k = MapStyle.scale
    if not Knowledge:enabled() then
        MapStyle.panel(x, y, w, 80 * k, 0.94)
        MapStyle.head(x, y, w - 14 * k, "Codex", "discovery off")
        MapStyle.text("Discovery is off in this game: everything is known.", 13, x + 14 * k, y + 44 * k, w, 22 * k,
            C.Ink3, 1, F.Italic)
        return
    end
    local gap = math.floor(16 * k)
    local colW = math.floor((w - gap) * 0.42)

    -- What is known, by kind and level.
    local tally, latest = {}, {}
    for _, space in ipairs({ "entity", "field", "system" }) do
        for key, record in pairs(Knowledge:all(space) or {}) do
            local t = tally[record.what] or { 0, 0, 0, 0, 0 }
            t[record.level + 1] = t[record.level + 1] + 1
            tally[record.what] = t
            if not record.start and record.level >= Level.Located then
                latest[#latest + 1] = { space = space, key = key, record = record }
            end
        end
    end
    local ix, iy, iw = ScreenKit.panel(x, y, colW, h, "What you know", nil, C.Cyan)
    local systems = tally.system
    local known = systems and (systems[2] + systems[3] + systems[4] + systems[5]) or 0
    iy = ScreenKit.row(ix, iy, iw, "Galaxy systems known", tostring(known))
    iy = iy + 12 * k
    local cols = { "DETECTED", "LOCATED", "SURVEYED", "MAPPED" }
    for i, head in ipairs(cols) do
        MapStyle.text(head, 9, ix, iy, iw * (0.4 + i * 0.15), 18 * k, C.Ink3, 1, F.Semibold, 1)
    end
    iy = iy + 22 * k
    for _, kind in ipairs(KINDS) do
        local t = tally[kind[1]] or { 0, 0, 0, 0, 0 }
        MapStyle.text(kind[2], 13, ix, iy, iw * 0.4, ScreenKit.ROW * k, C.Ink2, 1, F.Regular)
        for i = 1, 4 do
            local n = t[i + 1]
            MapStyle.text(tostring(n), 13, ix, iy, iw * (0.4 + i * 0.15), ScreenKit.ROW * k, n > 0 and C.Ink or C.Ink3,
                1, F.Number, 1)
        end
        iy = iy + ScreenKit.ROW * k
    end

    -- The latest finds.
    table.sort(latest, function(a, b) return a.record.at > b.record.at end)
    local lx = x + colW + gap
    ix, iy, iw = ScreenKit.panel(lx, y, x + w - lx, h, "Latest discoveries", string.format("%d", #latest), C.Gold)
    if #latest == 0 then ScreenKit.empty(ix, iy, iw, "Nothing found yet. Scan a system (H in flight) and fly close.") end
    for i = 1, math.min(#latest, MAX_LATEST) do
        if iy + ScreenKit.ROW * k > y + h - 8 * k then break end
        local item = latest[i]
        local record = item.record
        local level = DiscoveryDefs.LevelNames[record.level] or ""
        local label = nameOf(item.space, item.key, record) .. (record.first and "  ★ first" or "")
        iy = ScreenKit.row(ix, iy, iw, label, string.format("%s · %s", level:lower(), record.how),
            record.first and C.Gold or C.Ink)
    end
end

return CodexScreen
