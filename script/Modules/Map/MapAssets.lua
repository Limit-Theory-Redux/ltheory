local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local AssetsRenderSystem = require("Modules.UI.Systems.AssetsRenderSystem")
local FarAssets = require("Modules.Player.Managers.FarAssets")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")

-- The map's Assets panel (doc/script/map.md), at its left under the Missions panel: closed, a button
-- with the count of the player's assets; open (the button; its cross closes it), every ship and station
-- the player owns in the system with its hull, what it does and how far it is. A click on a name
-- selects it on the map and flies the view to it; a fleet ship's row has its standing orders as
-- toggles (`PlayerAssets.ordersFor`), and every row but the player's own ship a button that sends the
-- autopilot there. Under them, what the player has in other systems (`FarAssets`): a row a system
-- with its ships and stations, what they make and what was lost there, and a RECALL button that
-- orders its ships to the player's system (`FarAssets:recall`); then the ships on their way, with when
-- they arrive. Drawn immediately in the docked screens' style; its buttons go into the overlay's
-- (`MapOverlay`) list, which the map's input reads.

local MapAssets = {}

local C, F = MapStyle.Color, MapStyle.Font

local MAX_ROWS = 7
local MAX_FAR = 4

local function over(x, y, w, h)
    local mp = Input:mouse():position()
    return mp.x >= x and mp.x <= x + w and mp.y >= y and mp.y <= y + h
end

local function button(overlay, x, y, w, h, title, look, action, size)
    MapStyle.button(x, y, w, h, title, look, over(x, y, w, h), size or 11)
    overlay.ui.buttons[#overlay.ui.buttons + 1] = { x = x, y = y, w = w, h = h, action = action }
end

---A rate of credits a second as credits a minute, signed.
---@param rate number
---@return string
local function perMinute(rate)
    return string.format("%s%.0f CR/MIN", rate >= 0 and "+" or "", rate * 60)
end

---Seconds as m:ss.
---@param s number
---@return string
local function clock(s)
    s = math.max(0, math.floor(s + 0.5))
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

---The rows of the other systems, from `y`: each system's name, its ships and stations, its rate and
---what it made and lost since the player left, and its RECALL button; then the ships on their way.
---With `measure` only the height.
---@param overlay MapOverlay
---@param far table[] `FarAssets:summary()`
---@param journeys table[] `FarAssets:journeys()`
local function drawFar(overlay, far, journeys, x, y, w, k, measure)
    if #far == 0 and #journeys == 0 then return 0 end
    local n = math.min(#far, MAX_FAR)
    local m = math.min(#journeys, MAX_FAR)
    local rowH, tripH = 40 * k, 18 * k
    local hgt = 24 * k + n * rowH + (#far > n and 18 * k or 0) + m * tripH
    if measure then return hgt end
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    DrawEx.SimpleRect(x, y + 4 * k, w, 1, MapStyle.color(C.Line3))
    MapStyle.text("ELSEWHERE", 10, x, y + 8 * k, w, 14 * k, C.UpInk, 1, F.Semibold)
    local ly = y + 24 * k
    for i = 1, n do
        local r = far[i]
        local what = {}
        if r.ships > 0 then what[#what + 1] = string.format("%d ship%s", r.ships, r.ships == 1 and "" or "s") end
        if r.stations > 0 then what[#what + 1] = string.format("%d station%s", r.stations, r.stations == 1 and "" or "s") end
        if #what == 0 then what[1] = "nothing left" end
        MapStyle.text(r.name, 13, x + 10 * k, ly, w - 190 * k, 17 * k, C.Ink, 1, F.Medium)
        MapStyle.text(perMinute(r.rate), 11, x, ly, w - 76 * k, 17 * k, r.rate >= 0 and C.UpInk or C.DownInk, 1, F.Number, 1)
        if r.ordered > 0 then
            MapStyle.text("ORDER " .. clock(r.reachAt - now), 10, x, ly, w, 17 * k, C.Warn, 1, F.Number, 1)
        elseif r.ships > 0 then
            local bw, bh = math.floor(68 * k), math.floor(18 * k)
            button(overlay, x + w - bw, ly - 1 * k, bw, bh, "RECALL", MapStyle.Button.Primary,
                function() FarAssets:recall(r.system) end, 10)
        end
        local line = string.format("%s · made %.0f cr", table.concat(what, ", "), r.earned)
        MapStyle.text(line, 11, x + 10 * k, ly + 17 * k, w - 10 * k, 15 * k, C.Ink3, 1, F.Regular)
        if r.lost > 0 then
            MapStyle.text(string.format("%d LOST", r.lost), 11, x, ly + 17 * k, w, 15 * k, C.DownInk, 1, F.Number, 1)
        end
        ly = ly + rowH
    end
    if #far > n then
        MapStyle.text(string.format("+ %d more systems", #far - n), 11, x + 10 * k, ly, w, 16 * k, C.Ink3, 1, F.Italic)
        ly = ly + 18 * k
    end
    for i = 1, m do
        local j = journeys[i]
        MapStyle.text(string.format("%s → %s", j.name, FarAssets:systemName(j.to)), 11, x + 10 * k, ly, w - 60 * k,
            tripH, C.Ink2, 1, F.Regular)
        MapStyle.text(clock(j.arriveAt - now), 11, x, ly, w, tripH, C.Ink2, 1, F.Number, 1)
        ly = ly + tripH
    end
    return hgt
end

---Opens or closes the panel.
---@param overlay MapOverlay
---@param open boolean|nil Toggles when nil
function MapAssets.setOpen(overlay, open)
    if open == nil then open = not overlay.assetsOpen end
    overlay.assetsOpen = open
end

---Selects the asset's entity on the map and flies the view to it.
---@param view MapView
---@param entity Entity
local function focus(view, entity)
    view:showSystem(view.here)
    view:scanBodies()
    view:selectEntity(entity)
    if view.selected then view:flyTo(view.selected) end
end

---The panel drawn at `x`, `y`, `w` wide, or with `measure` only its height returned.
---@param overlay MapOverlay
---@param x number
---@param y number
---@param w number
---@param measure boolean|nil
---@return number
function MapAssets.draw(overlay, x, y, w, measure)
    local view, k = overlay.view, MapStyle.scale
    local rows = PlayerAssets:list()
    local far, journeys = FarAssets:summary(), FarAssets:journeys()
    local farShips, farStations = FarAssets:counts()
    if not overlay.assetsOpen then
        local bh = math.floor(30 * k)
        if measure then return bh end
        DrawEx.SimpleRect(x, y, w * 0.6, bh, MapStyle.color(C.Void, 0.75))
        button(overlay, x, y, w * 0.6, bh, string.format("ASSETS  %d", math.max(#rows - 1, 0) + farShips + farStations),
            MapStyle.Button.Plain,
            function() MapAssets.setOpen(overlay, true) end)
        return bh
    end
    local n = math.min(#rows, MAX_ROWS)
    -- A ship's row has a line more: its fleet groups, a toggle for each.
    local rowH, groupsH = 66 * k, 24 * k
    local function heightOf(row) return row.kind == "ship" and rowH + groupsH or rowH end
    local rowsH = 0
    for i = 1, n do rowsH = rowsH + heightOf(rows[i]) end
    local alone = #rows <= 1 and #far == 0 and #journeys == 0
    local ix, iw = x + 14 * k, w - 28 * k
    local farH = drawFar(overlay, far, journeys, ix, 0, iw, k, true)
    local hgt = 40 * k + math.max(rowsH, rowH) + (#rows > n and 18 * k or 0) + (alone and 24 * k or 0) + farH + 8 * k
    if measure then return hgt end

    MapStyle.panel(x, y, w, hgt, 0.92)
    local ly = MapStyle.head(x, y, w - 14 * k, "Your assets",
        string.format("%d ship%s and station%s", math.max(#rows - 1, 0), #rows == 2 and "" or "s", #rows == 2 and "" or "s"),
        C.UpInk)
    -- Its key opens the game menu's Command tab, so the panel closes with its cross.
    local s = math.floor(22 * k)
    local cx, cy = x + w - s - 8 * k, y + math.floor((34 * k - s) * 0.5)
    MapStyle.close(cx, cy, s)
    overlay.ui.buttons[#overlay.ui.buttons + 1] = { x = cx, y = cy, w = s, h = s, close = "assets",
        action = function() MapAssets.setOpen(overlay, false) end }
    local selected = view:selectedEntity()
    for i = 1, n do
        local row = rows[i]
        local isSel = selected ~= nil and selected.id == row.entity.id
        -- The hull as a bar the height of the row's text.
        local barH = 30 * k
        DrawEx.SimpleRect(ix, ly + 2 * k, 3 * k, barH, MapStyle.color(C.Line3))
        DrawEx.SimpleRect(ix, ly + 2 * k + barH * (1 - row.hull), 3 * k, barH * row.hull,
            MapStyle.color(AssetsRenderSystem.hullColor(row.hull)))
        -- The name selects it and flies the view there.
        local nx, nw = ix + 10 * k, iw - 100 * k
        local hot = over(nx, ly, nw, 18 * k)
        MapStyle.text(row.name, 14, nx, ly, nw, 18 * k, isSel and C.Cyan or (hot and C.Ink or C.Ink), 1,
            hot and F.Semibold or F.Medium)
        overlay.ui.buttons[#overlay.ui.buttons + 1] = { x = nx, y = ly, w = nw, h = 18 * k,
            action = function() focus(view, row.entity) end }
        MapStyle.text(row.kind == "flagship" and "YOU" or AssetsRenderSystem.distanceText(row.distance), 11, ix, ly, iw,
            18 * k, row.kind == "flagship" and C.UpInk or C.Ink2, 1, F.Number, 1)
        MapStyle.text(string.format("%s · %s", row.class, row.activity or ""), 11, nx, ly + 17 * k, iw - 10 * k, 15 * k,
            C.Ink3, 1, F.Regular)
        local by, bh = ly + 36 * k, math.floor(20 * k)
        if row.kind == "ship" then
            local bw = math.floor(52 * k)
            for j, o in ipairs(PlayerAssets.ordersFor(row)) do
                local bx = nx + (j - 1) * (bw + 4 * k)
                local look = (o[1] == row.orders) and MapStyle.Button.Selected
                    or (o[3] and MapStyle.Button.Plain or MapStyle.Button.Off)
                button(overlay, bx, by, bw, bh, o[2], look, function()
                    if o[3] then PlayerAssets:setOrders(row.entity, o[1]) end
                end, 10)
            end
        end
        if row.kind ~= "flagship" and view.pilot then
            local gw = math.floor(64 * k)
            button(overlay, ix + iw - gw, by, gw, bh, "GO TO", MapStyle.Button.Primary,
                function() view.pilot.engage(row.entity) end, 10)
        end
        -- Its fleet groups (`PlayerFleet`): 1-9 and 0, as the keys run; a click puts it in or out.
        if row.kind == "ship" then
            local gy, gw = by + bh + 4 * k, math.floor(22 * k)
            MapStyle.text("GROUPS", 9, nx, gy, 48 * k, bh, C.Ink3, 1, F.Semibold)
            local inGroup = {}
            for _, g in ipairs(PlayerFleet:groupsOf(row.entity)) do inGroup[g] = true end
            for j = 1, PlayerFleet.GROUPS do
                local g = j % PlayerFleet.GROUPS
                local on = inGroup[g] == true
                button(overlay, nx + 50 * k + (j - 1) * (gw + 3 * k), gy, gw, bh, tostring(g),
                    on and MapStyle.Button.Selected or MapStyle.Button.Plain, function()
                        PlayerFleet:setInGroup(row.entity, g, not on)
                    end, 10)
            end
        end
        ly = ly + heightOf(row)
    end
    if #rows > n then
        MapStyle.text(string.format("+ %d more", #rows - n), 11, ix + 10 * k, ly, iw, 16 * k, C.Ink3, 1, F.Italic)
    end
    if #rows > n then ly = ly + 18 * k end
    if alone then
        MapStyle.text("Only the ship you fly. A shipyard sells haulers, miners and fighters.", 12, ix, ly, iw,
            rowH * 0.5, C.Ink3, 1, F.Italic)
    end
    if #rows <= 1 then ly = ly + (alone and 24 * k or 0) end
    drawFar(overlay, far, journeys, ix, ly, iw, k)
    return hgt
end

return MapAssets
