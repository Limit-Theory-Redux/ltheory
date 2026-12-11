local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local AssetsRenderSystem = require("Modules.UI.Systems.AssetsRenderSystem")

-- The map's Assets panel (doc/script/map.md), at its left under the Missions panel: closed, a button
-- with the count of the player's assets; open (the button; its cross closes it), every ship and station
-- the player owns in the system with its hull, what it does and how far it is. A click on a name
-- selects it on the map and flies the view to it; a fleet ship's row has its standing orders as
-- toggles (`PlayerAssets.ordersFor`), and every row but the player's own ship a button that sends the
-- autopilot there. Drawn immediately in the docked screens' style; its buttons go into the overlay's
-- (`MapOverlay`) list, which the map's input reads.

local MapAssets = {}

local C, F = MapStyle.Color, MapStyle.Font

local MAX_ROWS = 7

local function over(x, y, w, h)
    local mp = Input:mouse():position()
    return mp.x >= x and mp.x <= x + w and mp.y >= y and mp.y <= y + h
end

local function button(overlay, x, y, w, h, title, look, action, size)
    MapStyle.button(x, y, w, h, title, look, over(x, y, w, h), size or 11)
    overlay.ui.buttons[#overlay.ui.buttons + 1] = { x = x, y = y, w = w, h = h, action = action }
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
    if not overlay.assetsOpen then
        local bh = math.floor(30 * k)
        if measure then return bh end
        DrawEx.SimpleRect(x, y, w * 0.6, bh, MapStyle.color(C.Void, 0.75))
        button(overlay, x, y, w * 0.6, bh, string.format("ASSETS  %d", math.max(#rows - 1, 0)), MapStyle.Button.Plain,
            function() MapAssets.setOpen(overlay, true) end)
        return bh
    end
    local n = math.min(#rows, MAX_ROWS)
    local rowH = 66 * k
    local hgt = 40 * k + math.max(n, 1) * rowH + (#rows > n and 18 * k or 0) + (#rows <= 1 and 24 * k or 0) + 8 * k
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
    local ix, iw = x + 14 * k, w - 28 * k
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
        ly = ly + rowH
    end
    if #rows > n then
        MapStyle.text(string.format("+ %d more", #rows - n), 11, ix + 10 * k, ly, iw, 16 * k, C.Ink3, 1, F.Italic)
    end
    if #rows <= 1 then
        MapStyle.text("Only the ship you fly. A shipyard sells haulers, miners and fighters.", 12, ix, ly, iw,
            rowH * 0.5, C.Ink3, 1, F.Italic)
    end
    return hgt
end

return MapAssets
