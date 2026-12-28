local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")
local MapScroll = require("Modules.Map.MapScroll")
local MapOutliner = require("Modules.Map.MapOutliner")
local OutlinerRows = require("Modules.Map.OutlinerRows")
local GameMenu = require("Modules.Map.GameMenu")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerWings = require("Modules.Player.Managers.PlayerWings")
local CommandList = require("Modules.Player.Managers.CommandList")
local FarAssets = require("Modules.Player.Managers.FarAssets")
local FleetOdds = require("Modules.Player.Managers.FleetOdds")
local AssetsRenderSystem = require("Modules.UI.Systems.AssetsRenderSystem")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

-- The Command screen's card (doc/script/map.md, "Command"), at its left: the one thing the player picked, with what
-- they can tell it. A single thing on the map keeps the map's own panel (`MapOverlay:drawPanel`), a fleet ship with
-- its orders added here (`orders`); this draws the cards of what is no single thing: a wing or several ships, a
-- mission, a project, and a system elsewhere.

local MapCommandCard = {}

local C, F = MapStyle.Color, MapStyle.Font
local Look = MapStyle.Button

-- The direct orders in the card's rows, four a row; a jump asks where to.
local ORDERS = { "follow", "hold", "guard", "resume", "attack", "assault", "dock" }
local MEMBERS_ID = "wing-members"

local function over(x, y, w, h)
    local mp = Input:mouse():position()
    return mp.x >= x and mp.x <= x + w and mp.y >= y and mp.y <= y + h
end

local function push(overlay, x, y, w, h, action)
    local b = { x = x, y = y, w = w, h = h, action = action }
    overlay.ui.buttons[#overlay.ui.buttons + 1] = b
    return b
end

local function button(overlay, x, y, w, h, title, look, action, size)
    local hot = over(x, y, w, h)
    MapStyle.button(x, y, w, h, title, look, hot, size or 10)
    push(overlay, x, y, w, h, action)
    return hot
end

local function caption(x, y, w, text)
    local k = MapStyle.scale
    MapStyle.text(text, 10, x, y, w, 16 * k, C.Ink3, 1, F.Semibold)
    DrawEx.SimpleRect(x, y + 17 * k, w, 1, MapStyle.color(C.Line3))
end

-- What the order buttons say for the ships they were last asked for.
local slots = { key = nil, assets = nil, list = nil }

---@param ships Entity[]
---@return { kind: string, name: string, hint: string|nil, enabled: boolean }[]
local function slotsOf(ships)
    local assets = PlayerAssets:list()
    local key = #ships .. ":" .. (ships[1] and ships[1].id or 0) .. ":" .. (ships[#ships] and ships[#ships].id or 0)
    if slots.key ~= key or slots.assets ~= assets then
        slots.key, slots.assets, slots.list = key, assets, PlayerFleet:orderSlots(ships, ORDERS)
        -- What they all fly now, if it is one order.
        local now
        for i, ship in ipairs(ships) do
            local own = PlayerFleet:headingFor(ship) and "move" or PlayerFleet:commandOf(ship) or "resume"
            if i == 1 then now = own elseif now ~= own then now = nil end
        end
        slots.now = now ~= "resume" and now or nil
        slots.work = {}
        local shared
        for i, ship in ipairs(ships) do
            local asset = PlayerAssets:rowOf(ship)
            if asset then
                for _, o in ipairs(PlayerAssets.ordersFor(asset)) do
                    local w = slots.work[o[1]] or { id = o[1], name = o[2], ships = {} }
                    if not slots.work[o[1]] then
                        slots.work[o[1]] = w
                        slots.work[#slots.work + 1] = w
                    end
                    if o[3] then w.ships[#w.ships + 1] = ship end
                end
                if i == 1 then shared = asset.orders elseif shared ~= asset.orders then shared = nil end
            end
        end
        slots.shared = shared
    end
    return slots.list
end

---What a fleet ship does and why, as a sentence of at most two lines `w` wide, kept with its row of the list.
---@param asset PlayerAssetRow
---@param w number
---@return string[]
function MapCommandCard.reason(asset, w)
    local said = asset.said
    if not said or said.w ~= w then
        local does, why = PlayerAssets.reasonOf(asset)
        local text = (does or ""):gsub("^%l", string.upper) .. (why and ": " .. why or "")
        said = { w = w, lines = MapStyle.wrap(text, F.Regular, 13, w, 2) }
        asset.said = said
    end
    return said.lines
end

---What fleet ships can be told, under a card: orders for now, the work they do when free, and for a single ship its
---ten groups. Drawn at `x`, `y`, `w` wide, or with `measure` only its height returned.
---@param overlay MapOverlay
---@param ships Entity[]
---@return number
function MapCommandCard.orders(overlay, ships, x, y, w, measure)
    local view, k = overlay.view, MapStyle.scale
    local rowH, gap = math.floor(24 * k), math.floor(4 * k)
    local head = 22 * k
    local single = #ships == 1
    local hgt = head + 2 * (rowH + gap) + 15 * k + head + rowH + gap + (single and head + rowH + gap or 0)
    if measure then return hgt end
    local list = slotsOf(ships)
    local selected = GameMenu.selectedLook()
    local hint
    caption(x, y, w, "ORDER NOW")
    local ly = y + head
    local bw = (w - 3 * gap) / 4
    for i, slot in ipairs(list) do
        local bx, by = x + (i - 1) % 4 * (bw + gap), ly + math.floor((i - 1) / 4) * (rowH + gap)
        local look = slots.now == slot.kind and selected or slot.enabled and Look.Plain or Look.Off
        local hot = button(overlay, bx, by, bw, rowH, slot.name:gsub(" me$", ""):upper(), look, function()
            if not slot.enabled then return end
            PlayerFleet:command(ships, slot.kind)
            PlayerAssets:rebuild()
        end)
        if hot then hint = slot.hint end
    end
    button(overlay, x + 3 * (bw + gap), ly + rowH + gap, bw, rowH, "JUMP", slots.now == "jump" and selected or Look.Plain,
        function()
            local mp = Input:mouse():position()
            view:openItems("Jump to", function()
                local items = {}
                for _, system in ipairs(PlayerFleet:jumpTargets()) do
                    items[#items + 1] = { system.name, function()
                        PlayerFleet:command(ships, "jump", system.id)
                        PlayerAssets:rebuild()
                    end }
                end
                return items
            end, mp.x, mp.y)
        end)
    ly = ly + 2 * (rowH + gap)
    if hint then MapStyle.text(MapStyle.fit(hint, F.Regular, 11, w), 11, x, ly - 2 * k, w, 14 * k, C.Ink3, 1, F.Regular) end
    ly = ly + 15 * k
    -- Ships lent to the player work for their realm when free.
    if #slots.work > 0 then caption(x, ly, w, "WORK WHEN FREE") end
    ly = ly + head
    bw = (w - 4 * gap) / 5
    for i, work in ipairs(slots.work) do
        local look = slots.shared == work.id and selected or #work.ships > 0 and Look.Plain or Look.Off
        button(overlay, x + (i - 1) * (bw + gap), ly, bw, rowH, work.name, look, function()
            for _, ship in ipairs(work.ships) do PlayerFleet:setOrders(ship, work.id) end
            PlayerAssets:rebuild()
        end)
    end
    ly = ly + rowH + gap
    if single then
        caption(x, ly, w, "WINGS")
        ly = ly + head
        local groups = PlayerFleet:groupsOf(ships[1])
        bw = (w - 9 * gap) / 10
        for i, n in ipairs(PlayerWings.ORDER) do
            local on = false
            for _, g in ipairs(groups) do on = on or g == n end
            button(overlay, x + (i - 1) * (bw + gap), ly, bw, rowH, tostring(n), on and selected or Look.Plain, function()
                PlayerFleet:setInGroup(ships[1], n, not on)
                CommandList.changed = true
            end, 11)
        end
    end
    return hgt
end

---The card of a wing, or of several picked ships (`n` nil): its ships, each with its hull and a cross that takes it
---out, and their orders.
---@param overlay MapOverlay
---@param n integer|nil
---@param ships Entity[]
local function wingCard(overlay, n, ships, x, y, w, measure, room)
    local view, k = overlay.view, MapStyle.scale
    local rowH, pad = math.floor(22 * k), 14 * k
    local ordersH = #ships > 0 and MapCommandCard.orders(overlay, ships, 0, 0, w - 2 * pad, true) or 0
    local footH = 34 * k
    local chrome = 40 * k + ordersH + footH + 12 * k
    local heights = {}
    for i = 1, #ships do heights[i] = rowH end
    local first, count, rowsH = MapScroll.window(MEMBERS_ID, heights, math.max(3 * rowH, room - chrome))
    if #ships == 0 then rowsH = rowH end
    local hgt = chrome + rowsH
    if measure then return hgt end
    local byKey = MapOutliner.model(overlay).byKey
    MapStyle.panel(x, y, w, hgt, 0.95)
    local panel = push(overlay, x, y, w, hgt, function() end)
    -- The wing's card stands for its row: ships can be dropped on it.
    if n then panel.list, panel.row = true, byKey[CommandList.wingKey(n)] end
    local accent = GameMenu.accent()
    local ly = MapStyle.head(x, y, w, "")
    local tx = x + pad
    if n then
        MapOutliner.number(n, tx, y, 34 * k, accent)
        tx = tx + 24 * k
    end
    local title = (n and PlayerWings:nameOf(n) or OutlinerRows.counted(#ships, "ship") .. " picked"):upper()
    local strength = FleetOdds:strengthOf(ships)
    local note = n and OutlinerRows.counted(#ships, "ship") or nil
    if strength >= 0.5 then
        note = (note and note .. ", " or "") .. string.format("strength %d", math.floor(strength + 0.5))
    end
    local noteW = note and MapStyle.font(F.Regular, 12):getSize2(note).x or 0
    title = MapStyle.fit(title, F.Semibold, 15, w - noteW - (n and 80 or 40) * k)
    MapStyle.text(title, 15, tx, y, w, 34 * k, C.Ink, 1, F.Semibold)
    if n then
        local px = tx + MapStyle.font(F.Semibold, 15):getSize2(title).x + 6 * k
        local hot = over(px, y + 7 * k, 20 * k, 20 * k)
        MapOutliner.icon(Style.Icon.Pencil, 11, px, y + 7 * k, 20 * k, 20 * k, hot and C.Ink or accent)
        push(overlay, px, y + 7 * k, 20 * k, 20 * k, function() view:nameWing(n) end)
    end
    if note then MapStyle.text(note, 12, x, y, w - pad, 34 * k, C.Ink3, 1, F.Regular, 1) end
    if #ships == 0 then
        MapStyle.text("No ships yet. Drag some in.", 12, x + pad, ly, w, rowH, C.Ink3, 1, F.Italic)
    end
    for i = first, first + count - 1 do
        local ship = ships[i]
        local row = byKey[CommandList.assetKey(ship)]
        local my = ly + (i - first) * rowH
        if row then
            local hot = over(x + 1, my, w - 2, rowH)
            if row.sign and row.sign.rank >= 3 then
                DrawEx.SimpleRect(x + 1, my, w - 2, rowH, MapStyle.color(C.DownDim, 0.7))
            elseif hot then
                DrawEx.SimpleRect(x + 1, my, w - 2, rowH, MapStyle.color(C.Raise, 0.7))
            end
            MapOutliner.icon(row.icon, 11, x + 8 * k, my, 18 * k, rowH, C.Ink3)
            local right = x + w - (n and 32 or 14) * k
            MapOutliner.bar(right - 32 * k, my, 32 * k, rowH, row.hull, AssetsRenderSystem.hullColor(row.hull))
            local name = OutlinerRows.fit(row.name, F.Medium, 13, 150 * k)
            local nw = MapStyle.font(F.Medium, 13):getSize2(name).x
            MapStyle.text(name, 13, x + 32 * k, my, w, rowH, C.Ink, 1, F.Medium)
            local note = OutlinerRows.fit(row.short or row.note or "", F.Regular, 12,
                right - 42 * k - x - 38 * k - nw)
            MapStyle.text(note, 12, x, my,
                right - 40 * k - x, rowH, row.sign and row.sign.color or C.Ink3, 1, F.Regular, 1)
            local b = push(overlay, x, my, w, rowH, function() end)
            b.list, b.row = true, row
            if n then
                local s = math.floor(18 * k)
                local cx, cy = x + w - s - 8 * k, my + (rowH - s) * 0.5
                MapStyle.close(cx, cy, s)
                push(overlay, cx, cy, s, s, function()
                    PlayerFleet:setInGroup(ship, n, false)
                    PlayerFleet:select(PlayerFleet:group(n), n)
                    CommandList.changed = true
                end)
            end
        end
    end
    if #ships > 0 then MapScroll.bar(MEMBERS_ID, x, ly, w, rowsH, first, count, #ships) end
    ly = ly + rowsH + 6 * k
    if #ships > 0 then MapCommandCard.orders(overlay, ships, x + pad, ly, w - 2 * pad) end
    ly = ly + ordersH
    DrawEx.SimpleRect(x + 1, ly + 2 * k, w - 2, 1, MapStyle.color(C.Line3))
    local by, bh = ly + 9 * k, math.floor(24 * k)
    if n then
        local adding = view.adding == n
        button(overlay, x + pad, by, 150 * k, bh, adding and "CLICK SHIPS, ESC ENDS" or "ADD SHIPS",
            adding and GameMenu.selectedLook() or Look.Plain, function()
                if adding then view.adding = nil else view:beginAdding(n) end
            end)
        button(overlay, x + w - pad - 90 * k, by, 90 * k, bh, "END WING", Look.Plain, function() view:endWing(n) end)
    else
        button(overlay, x + pad, by, 110 * k, bh, "CREATE WING", GameMenu.selectedLook(), function() view:createWing(ships) end)
    end
    return hgt
end

---A card of lines and, under them, buttons.
---@param overlay MapOverlay
---@param id string
---@param title string
---@param note string|nil
---@param lines table[] { label, value, color } rows, or { text } for words over the card's width
---@param buttons { [1]: string, [2]: table, [3]: fun() }[]
local function linesCard(overlay, id, title, note, lines, buttons, x, y, w, measure, room)
    local k = MapStyle.scale
    local rowH, pad = math.floor(21 * k), 14 * k
    local items, heights = {}, {}
    for _, line in ipairs(lines) do
        if line.text then
            for _, text in ipairs(MapStyle.wrap(line.text, F.Regular, 12, w - 2 * pad)) do items[#items + 1] = { text = text } end
        else
            items[#items + 1] = line
        end
    end
    for i = 1, #items do heights[i] = rowH end
    local chrome = 40 * k + (#buttons > 0 and 38 or 0) * k + 8 * k
    local first, count, rowsH = MapScroll.window(id, heights, math.max(rowH, room - chrome))
    local hgt = chrome + rowsH
    if measure then return hgt end
    MapStyle.panel(x, y, w, hgt, 0.95)
    push(overlay, x, y, w, hgt, function() end)
    local ly = MapStyle.head(x, y, w, MapStyle.fit(title, F.Semibold, 13, w - 90 * k), nil, C.Ink)
    if note then MapStyle.text(note, 12, x, y, w - pad, 34 * k, C.Ink3, 1, F.Regular, 1) end
    MapScroll.bar(id, x, ly, w, rowsH, first, count, #items)
    for i = first, first + count - 1 do
        local line = items[i]
        if line.text then
            MapStyle.text(line.text, 12, x + pad, ly, w, rowH, C.Ink2, 1, F.Regular)
        else
            MapStyle.row(x + pad, ly, w - 2 * pad, rowH, line[1], line[2], line[3])
        end
        ly = ly + rowH
    end
    local bx = x + pad
    for _, b in ipairs(buttons) do
        local bw = MapStyle.font(F.Medium, 10):getSize2(b[1]).x + 22 * k
        button(overlay, bx, ly + 8 * k, bw, math.floor(24 * k), b[1], b[2], b[3])
        bx = bx + bw + 6 * k
    end
    return hgt
end

---@param overlay MapOverlay
---@param row OutlinerRow
local function missionCard(overlay, row, x, y, w, measure, room)
    local MissionSystem = require("Modules.Missions.Systems.MissionSystem")
    local MissionManager = require("Modules.Missions.Managers.MissionManager")
    local GuideMissions = require("Modules.Missions.Sources.GuideMissions")
    local mission = row.mission
    local line = require("Modules.Missions.Managers.MissionHud").lineOf(mission)
    if not line then return 0 end
    local tracked = MissionSystem:tracked()
    local isTracked = tracked ~= nil and tracked.id == mission.id
    local tutorial = line.source == "tutorial"
    local buttons = {
        { isTracked and "TRACKED" or "TRACK", isTracked and GameMenu.selectedLook() or Look.Plain,
            function() MissionSystem:track(mission) CommandList.changed = true end },
        { tutorial and "SKIP" or "DROP", Look.Plain, function()
            MissionSystem:drop(mission, tutorial and "skipped" or "dropped")
            CommandList.changed = true
        end },
    }
    local data = MissionManager:dataOf(mission)
    if data and GuideMissions.owns(data.kind) then
        buttons[3] = { "END GUIDE", Look.Plain, function() GuideMissions.stop() CommandList.changed = true end }
    end
    return linesCard(overlay, "mission-card", line.title, "Mission", { { text = line.step or "" } }, buttons,
        x, y, w, measure, room)
end

---@param overlay MapOverlay
---@param row OutlinerRow
local function projectCard(overlay, row, x, y, w, measure, room)
    local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
    local data = require("Modules.Projects.Managers.ProjectManager"):dataOf(row.project)
    if not data then return 0 end
    local lines = { { "State", (data.status:gsub("^%l", string.upper)), row.sign and row.sign.color or nil } }
    if row.note and row.note ~= data.status then lines[#lines + 1] = { "Progress", row.note } end
    lines[#lines + 1] = { "Money held for it", string.format("%.0f cr", data.escrow or 0) }
    lines[#lines + 1] = { "Spent", string.format("%.0f cr", data.spent or 0) }
    if data.note then lines[#lines + 1] = { text = data.note } end
    local contract = PlayerOperations:contractText(data)
    if contract then lines[#lines + 1] = { text = contract } end
    return linesCard(overlay, "project-card", row.name, "Project", lines, {}, x, y, w, measure, room)
end

---@param overlay MapOverlay
---@param row OutlinerRow
local function farCard(overlay, row, x, y, w, measure, room)
    local far = row.far
    local lines = {
        { "Ships", tostring(far.ships) }, { "Stations", tostring(far.stations) },
        { "Makes", OutlinerRows.perMinute(far.rate), far.rate < 0 and C.DownInk or C.UpInk },
        { "Made since you left", string.format("%.0f cr", far.earned) },
    }
    if far.lost > 0 then lines[#lines + 1] = { "Lost", OutlinerRows.counted(far.lost, "ship"), C.DownInk } end
    if row.orders then lines[#lines + 1] = { "Order", row.orders, C.Warn } end
    if #far.names > 0 then lines[#lines + 1] = { text = table.concat(far.names, ", ") } end
    local buttons = { { "SHOW", Look.Plain, function() overlay.view:flyToRow(row) end } }
    if far.ships > 0 and far.ordered == 0 then
        buttons[2] = { "RECALL", GameMenu.selectedLook(), function()
            FarAssets:recall(far.system)
            CommandList.changed = true
        end }
    end
    return linesCard(overlay, "far-card", far.name, "Elsewhere", lines, buttons, x, y, w, measure, room)
end

---The card drawn at `x`, `y`, `w` wide, or with `measure` only its height returned; 0 with nothing picked.
---@param overlay MapOverlay
---@param x number
---@param y number
---@param w number
---@param measure boolean|nil
---@param room number
---@return number
function MapCommandCard.draw(overlay, x, y, w, measure, room)
    local view = overlay.view
    local pick = view:listPick()
    if pick then
        local row = MapOutliner.model(overlay).byKey[pick.key]
        if row and row.kind == "wing" then return wingCard(overlay, row.wing, row.ships, x, y, w, measure, room) end
        if row and row.kind == "mission" then return missionCard(overlay, row, x, y, w, measure, room) end
        if row and row.kind == "project" then return projectCard(overlay, row, x, y, w, measure, room) end
        if row and row.kind == "far" then return farCard(overlay, row, x, y, w, measure, room) end
        view.listPicked, view.adding = nil, nil
    end
    local entry = view.selected and view.selected.entry
    if entry and entry.own and entry.kind == "ship" and #PlayerFleet.selection.ids > 1 and PlayerFleet:isPicked(entry.entity) then
        local ships = PlayerFleet:selected()
        if #ships > 1 then return wingCard(overlay, nil, ships, x, y, w, measure, room) end
    end
    return overlay:drawPanel(x, y, w, measure, room)
end

return MapCommandCard
