local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local MissionManager = require("Modules.Missions.Managers.MissionManager")
local MissionHud = require("Modules.Missions.Managers.MissionHud")
local MissionSystem = require("Modules.Missions.Systems.MissionSystem")
local MissionRenderSystem = require("Modules.UI.Systems.MissionRenderSystem")

-- The map's Missions panel (doc/script/missions.md), at its left under the title: closed, a button
-- with the count of active missions; open (the button; its cross closes it), every active mission with
-- its step and the buttons to track it and to drop it (a tutorial is skipped), then the missions that
-- ended, the newest first, with how they ended. The game menu's Missions screen draws it open too. Drawn immediately in the docked screens' style; its buttons go
-- into the overlay's (`MapOverlay`) list, which the map's input reads.

local MapMissions = {}

local C, F = MapStyle.Color, MapStyle.Font

local MAX_ACTIVE = 6
local MAX_ENDED = 5

local function button(overlay, x, y, w, h, title, look, action)
    local mp = Input:mouse():position()
    local over = mp.x >= x and mp.x <= x + w and mp.y >= y and mp.y <= y + h
    MapStyle.button(x, y, w, h, title, look, over, 11)
    overlay.ui.buttons[#overlay.ui.buttons + 1] = { x = x, y = y, w = w, h = h, action = action }
end

---Opens or closes the panel; opening it is told as the player's use of "missions".
---@param overlay MapOverlay
---@param open boolean|nil Toggles when nil
function MapMissions.setOpen(overlay, open)
    if open == nil then open = not overlay.missionsOpen end
    if open and not overlay.missionsOpen then
        require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "missions" })
    end
    overlay.missionsOpen = open
end

---The panel drawn at `x`, `y`, `w` wide, or with `measure` only its height returned.
---@param overlay MapOverlay
---@param x number
---@param y number
---@param w number
---@param measure boolean|nil
---@param inScreen boolean|nil Drawn as the game menu's Missions screen: no cross, and its key closes it
---@return number
function MapMissions.draw(overlay, x, y, w, measure, inScreen)
    local k = MapStyle.scale
    local active = MissionManager:active()
    if not overlay.missionsOpen then
        local bh = math.floor(30 * k)
        if measure then return bh end
        DrawEx.SimpleRect(x, y, w * 0.6, bh, MapStyle.color(C.Void, 0.75))
        button(overlay, x, y, w * 0.6, bh, string.format("MISSIONS  %d", #active), MapStyle.Button.Plain,
            function() MapMissions.setOpen(overlay, true) end)
        return bh
    end
    local ended = MissionManager:all(false)
    table.sort(ended, function(a, b)
        return MissionManager:dataOf(a).endedAt < MissionManager:dataOf(b).endedAt
    end)
    local nActive, nEnded = math.min(#active, MAX_ACTIVE), math.min(#ended, MAX_ENDED)
    local rowH, endH = 74 * k, 22 * k
    local hgt = 40 * k + math.max(nActive, 1) * rowH + (nEnded > 0 and (26 * k + nEnded * endH) or 0) + (inScreen and 30 or 8) * k
    if measure then return hgt end

    MapStyle.panel(x, y, w, hgt, 0.92)
    local ly = MapStyle.head(x, y, w - 14 * k, "Missions", string.format("%d active", #active), C.Mission)
    -- On the map its keys open the game menu's tab, so the panel closes with its cross.
    if not inScreen then
        local s = math.floor(22 * k)
        local cx, cy = x + w - s - 8 * k, y + math.floor((34 * k - s) * 0.5)
        MapStyle.close(cx, cy, s)
        overlay.ui.buttons[#overlay.ui.buttons + 1] = { x = cx, y = cy, w = s, h = s, close = "missions",
            action = function() MapMissions.setOpen(overlay, false) end }
    end
    local ix, iw = x + 14 * k, w - 28 * k
    local tracked = MissionSystem:tracked()
    if #active == 0 then
        MapStyle.text("No missions. Examine a wreck, or take a contract at a station.", 12, ix, ly, iw, rowH * 0.5,
            C.Ink3, 1, F.Italic)
    end
    for i = 1, nActive do
        local mission = active[i]
        local line = MissionHud.lineOf(mission)
        if line then
            local isTracked = tracked ~= nil and tracked.id == mission.id
            local accent = isTracked and C.Mission or C.Ink
            DrawEx.SimpleTri(ix + 4 * k, ly + 4 * k, ix + 8 * k, ly + 9 * k, ix + 4 * k, ly + 14 * k,
                MapStyle.color(isTracked and C.Mission or C.Ink3))
            MapStyle.text(line.title, 14, ix + 14 * k, ly, iw - 90 * k, 18 * k, accent, 1, F.Semibold)
            MapStyle.text(MissionRenderSystem.sourceName(line.source), 10, ix, ly, iw, 18 * k, C.Ink3, 1, F.Number, 1)
            MapStyle.text(line.step or "", 12, ix + 14 * k, ly + 20 * k, iw - 14 * k, 16 * k, C.Ink2, 1, F.Regular)
            local by, bw, bh = ly + 42 * k, math.floor(92 * k), math.floor(22 * k)
            button(overlay, ix + 14 * k, by, bw, bh, isTracked and "TRACKED" or "TRACK",
                isTracked and MapStyle.Button.Selected or MapStyle.Button.Plain,
                function() MissionSystem:track(mission) end)
            local tutorial = line.source == "tutorial"
            button(overlay, ix + 14 * k + bw + 8 * k, by, bw, bh, tutorial and "SKIP" or "DROP", MapStyle.Button.Off,
                function() MissionSystem:drop(mission, tutorial and "skipped" or "dropped") end)
        end
        ly = ly + rowH
    end
    if #active == 0 then ly = ly + rowH end
    if nEnded > 0 then
        DrawEx.SimpleRect(x + 1, ly, w - 2, 1, MapStyle.color(C.Line3))
        MapStyle.text("ENDED", 10, ix, ly + 4 * k, iw, 18 * k, C.Ink3, 1, F.Semibold)
        ly = ly + 26 * k
        for i = #ended, #ended - nEnded + 1, -1 do
            local line = MissionHud.lineOf(ended[i])
            if line then
                local complete = line.status == "complete"
                MapStyle.text(line.title, 12, ix, ly, iw * 0.6, endH, C.Ink2, 1, F.Regular)
                local outcome = MissionRenderSystem.outcomeName(line.status):gsub("^MISSION ", "")
                MapStyle.text(outcome, 10, ix, ly, iw, endH, complete and C.Gold or C.Ink3, 1, F.Number, 1)
            end
            ly = ly + endH
        end
    end
    if inScreen then
        MapStyle.text(ControlsHelp.keysOf(GeneralActions.Missions) .. "  CLOSE", 10, ix, y + hgt - 24 * k, iw, 18 * k,
            C.Ink3, 1, F.Number, 1)
    end
    return hgt
end

return MapMissions
