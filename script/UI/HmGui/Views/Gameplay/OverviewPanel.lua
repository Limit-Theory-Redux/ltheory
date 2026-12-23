local UIMouse = require("Input.UIMouse")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local LineIcon = require("UI.HmGui.Components.LineIcon")
local BountyBadge = require("UI.BountyBadge")
local SystemOverview = require("Modules.Navigation.Systems.SystemOverview")
local ConstructComponents = require("Modules.Constructs.Components")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")

-- The overview: what is in the star system, on the right of the screen (O
-- opens and closes it). Drawn by the in-game view (InGame.lua); the list is
-- SystemOverview's and the actions are the game's (Meridian:lookAt,
-- approach, dockAt, jumpVia, lockTarget, attackTarget, showOnMap).
--
--   left click     select a row
--   double click   approach it on the autopilot
--   right click    the context menu
--   wheel          scroll the list
--   column heads   sort by that column; again to reverse it
--   filter buttons show or hide a category; drag one onto another to
--                  rearrange them (the order is remembered)
--
-- The filters and the sort are remembered (GameState.ui.overview*, saved in
-- user.ini). While the panel is up the cursor is free and the mouse does not
-- steer (Meridian:updateOverview), and the panel tells the cameras
-- when the cursor is over it (UIMouse.overPanel), so a right click on a row
-- opens the menu rather than starting an orbit drag, the wheel scrolls the
-- list rather than zooming, and a left click is not the fire button.
--
-- Immediate-mode HmGui: the panel asks FocusType.Scroll whether the cursor is
-- anywhere over it (nothing inside it asks for Scroll, so it gets the answer
-- for its whole area), while its rows, buttons and menu items ask
-- FocusType.Mouse, which goes to the innermost asker.

local OverviewPanel = {}

local E = require("UI.HmGui.Styles.EdgeStyle")
local ContextMenu = require("UI.HmGui.Views.Gameplay.ContextMenu")
local C = E.color
local WHITE = C.text
local GREY = C.sub
local DIM = C.dim
local ACCENT = C.teal
local GOLD = C.gold
local ROW_HOVER = C.hover
local ROW_SELECTED = E.alpha(C.teal, 0.16)
local ROW_TARGET = E.alpha(C.gold, 0.12)
local CHIP_ON = C.tealWash
local CHIP_OFF = C.none
local BAR_BG = C.hair
local BAR_KNOB = E.alpha(C.white, 0.30)
local BAR_KNOB_HELD = C.teal
local BAR_HOVER = E.alpha(C.white, 0.14)
local NO_COLOR = C.none

--- Each category's icon (LineIcon): what a row is is told by its icon, the
--- names are neutral; colour is kept for what it means (a ship's faction,
--- hostile, a resource's tier, the target).
local CATEGORY_ICONS = LineIcon.CATEGORY
local ICON = 14
local HOSTILE = C.hostile

-- The fade on the panel's left: it reads as part of the screen's edge
local FADE = 56
local EDGE_PAD = 32

--- Sizes in HUD pixels (1080p): the panel, its columns, its rows.
local WIDTH = 440
local COL_ICON, COL_NAME, COL_KIND, COL_DIST = 20, 204, 84, 96
local BAR_WIDTH = 10      -- wide enough to grab
local ROW_HEIGHT = 24
local TOP_PAD = 16
local MIN_ROWS = 4
local RIGHT_LANE_GAP = 12
local DOUBLE_CLICK = 0.35 -- seconds
local WHEEL_ROWS = 3      -- rows a notch of the wheel scrolls
local CHIPS_PER_ROW = 4   -- filter buttons per row (they wrap: all seven never fit one)
local CHIP_GAP = 3
local DRAG_START = 6      -- screen pixels a held filter button moves before it is dragged

---@type TimeStamp|nil
local clock = nil
---@return number seconds
local function now()
    clock = clock or TimeStamp.Now()
    return clock:getElapsed()
end

--- The last left click, for spotting a double click.
local lastClick = { entity = nil, time = -1 }
--- The first row shown (0 = the top of the list).
local scroll = 0
--- The knob being dragged: where the cursor and the list were when it was
--- grabbed, or nil.
---@type { y: number, scroll: integer }|nil
local drag = nil
--- A filter button pressed: { category, x, y (screen pixels), moved }. It
--- becomes a drag once the cursor has moved DRAG_START pixels; let go
--- without moving and it was a click.
---@type { category: string, x: number, y: number, moved: boolean }|nil
local chipDrag = nil

local same = SystemOverview.same
---@type fun()
local drawBrief -- below

---@param entry OverviewEntry
---@return Color its icon's tint
local function colorOf(entry)
    if entry.category == "ship" then
        if entry.hostile then return HOSTILE end
        local c = entry.color
        if c then return E.rgb(c, 1) end
    elseif entry.category == "resource" or entry.category == "salvage" then
        local c = entry.color
        if c then return E.rgb(c, 1) end
    end
    return C.sub
end

--- The entity the autopilot is flying to, if it is flying to one.
---@return Entity|nil
local function autopilotTarget()
    local ship = Meridian.playerShip
    local ap = ship and ship:isValid() and ship:get(ConstructComponents.AutoPilot)
    if ap and ap:isActive() then return ap:getTargetEntity() end
    return nil
end

--- A text in a column of fixed width, aligned in it. The width is on a
--- container around the text, as the Button does it: the column holds its
--- width whatever the text's length.
---@type fun(marker: string, entry: OverviewEntry, maxChars: integer, width: number, color: Color, size: number)
local nameCell
---@param value string
---@param width number
---@param color Color
---@param size number
---@param align? AlignHorizontal
local function cell(value, width, color, size, align)
    E.cell(value, width, E.font(size), color, align)
end

--- The name column: what is pointed at it, then (a ship with a bounty on
--- it) the bounty badge, then its name.
---@param marker string
---@param entry OverviewEntry an overview entry
---@param _maxChars integer
---@param width number
---@param color Color
---@param size number
nameCell = function(marker, entry, _maxChars, width, color, size)
    local badge = BountyBadge.of(entry.entity)
    if not badge then
        cell(marker .. entry.name, width, color, size)
        return
    end
    local f = E.font(size)
    local markerW = marker ~= "" and (f:getSize(marker).z + 4) or 0
    local badgeW = (size + 2) + 4
    local availW = math.max(16, width - markerW - badgeW)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(width)
    Gui:setClipping(true)
    Gui:setSpacing(4)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    if marker ~= "" then Gui:text(marker, f, color) end
    BountyBadge.gui(size + 2, badge)
    Gui:text(E.truncate(entry.name, f, availW), f, color)
    Gui:endContainer()
end

--- An empty box: a gap, or a bar.
---@param width number
---@param height number
---@param color? Color
local function box(width, height, color)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, math.max(0, height))
    Gui:setBackgroundColor(color or NO_COLOR)
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The context menu
------------------------------------------------------------------------------

--- What can be done to an entry, in menu order: { label, enabled, run }.
---@param entry OverviewEntry
---@return ContextMenuAction[]
local function actionsFor(entry)
    local game = Meridian
    ---@type ContextMenuAction[]
    local items = {}
    -- (the scan's own key: the same scan without the menu)
    local scanKey = ControlsHelp.keyOf(GeneralActions.SensorScan)
    ---@param label string
    ---@param run fun()
    ---@param enabled? boolean
    ---@param key? string
    local function add(label, run, enabled, key)
        items[#items + 1] = { label = label, enabled = enabled ~= false, run = run, key = key }
    end

    -- Ships: lock, attack, orbit at optimal, release (not the player's own drones and hires)
    if entry.category == "ship" and entry.faction ~= "player" and not entry.signature then
        if game:isTarget(entry.entity) then
            if not game.attacking and not entry.hostile then
                add("Attack", function() game:attackTarget(entry.entity, entry.name, entry.faction) end)
            end
            add("Clear target", function() game:releaseTarget(entry.entity) end)
        else
            add("Target", function() game:lockTarget(entry.entity, entry.name, entry.faction) end)
            if not entry.hostile then
                add("Attack", function() game:attackTarget(entry.entity, entry.name, entry.faction) end)
            end
        end
        -- (the O key does the same for the locked target)
        local orbitKey = ControlsHelp.keyOf(GeneralActions.OrbitTarget)
        if game:isOrbitingEntity(entry.entity) then
            add("Stop orbiting", function() game:orbitAtOptimal(entry.entity) end, true, orbitKey)
        else
            add(string.format("Orbit at optimal (%s)",
                UniverseScaleConfig:formatDistance(game:orbitRangeFor(entry.entity))),
                function() game:orbitAtOptimal(entry.entity) end, true, orbitKey)
        end
    end

    -- Rocks, moons and planets: the mining laser's or a lance's target (a
    -- field is a place, not a rock; a moon or a planet is cut at its surface)
    local planetLance = game:miningMount(nil, "planet") ~= nil
    if (entry.category == "asteroid" and not entry.asteroidField) or entry.kind == "Moon"
        or (entry.kind == "Planet" and planetLance) then
        -- A planet takes a Planetary Lance, a moon either lance, a rock a
        -- mining laser
        local tool = entry.kind == "Planet" and planetLance
            or entry.kind == "Moon" and (planetLance or game:miningMount(nil, "moon") ~= nil)
            or entry.kind ~= "Planet" and entry.kind ~= "Moon" and game:miningMount(nil, "mining") ~= nil
        if tool then
            if game:isMining() then
                add("Stop mining", function() game:stopMining("Mining stopped.") end)
            else
                add("Mine", function()
                    game:targetRock(entry.entity, entry.name)
                    game:toggleMining()
                end, game:rockInfoFor(entry.entity) ~= nil)
            end
        end
        if game:isTarget(entry.entity) then
            add("Clear target", function() game:releaseTarget(entry.entity) end)
        else
            add("Target for mining", function() game:targetRock(entry.entity, entry.name) end)
        end
    end

    -- Salvage hulks: the Tractor Beam Mk I's target
    if entry.salvageHulk then
        if game:salvageMount() then
            if game:isSalvaging() then
                add("Stop salvaging", function() game:stopSalvage("Salvaging stopped.") end)
            else
                add("Salvage", function()
                    game:targetSalvage(entry.entity, entry.name)
                    game:toggleSalvage()
                end)
            end
        end
        if game:isTarget(entry.entity) then
            add("Clear target", function() game:releaseTarget(entry.entity) end)
        else
            add("Target for salvaging", function() game:targetSalvage(entry.entity, entry.name) end)
        end
    end

    -- A cargo cache opens as the ship holds close to it; a loot canister is
    -- drawn in by the tractor once the ship is near
    if entry.salvageCache then
        local reach = require("Shared.Data.ExplorationData").salvage().cacheScanRange
        add("Open (fly in close)", function() game:approach(entry.entity, entry.name, reach * 0.5) end)
    elseif entry.lootCanister then
        add("Collect (fly in close)", function()
            game:approach(entry.entity, entry.name, Config.game.loot.tractorRange * 0.5)
        end)
    end

    -- A gas cloud is scooped, a radiation zone collected, from inside it
    local zone = entry.resourceZone
    if zone then
        local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
        local info = ResourceZones.KINDS[zone.kind]
        local here = game:shipPosition()
        local rift = zone.kind == "rift"
        local at = rift and (require("Modules.Exploration.Managers.Rifts").at(here))
            or zone.kind == "gas" and (ResourceZones:activeGasZone(here))
            or zone.kind == "radiation" and (ResourceZones:activeRadiationZone(here)) or nil
        local inside = at == zone
        local job = game:activeHarvestJob()
        local running = job ~= nil and job.zone == zone
        local function toggle()
            if rift then
                game:toggleHarrow(nil, job and job.reverse)
            elseif zone.kind == "gas" then
                game:toggleScoop()
            else
                game:toggleCollector()
            end
        end
        if game:toolMountOfKind(info.tool) then
            if running then
                add("Stop " .. info.toolName, toggle)
            elseif inside then
                add("Start " .. info.toolName, toggle)
                if rift then add("Close the rift", function() game:toggleHarrow(nil, true) end) end
            end
        end
        if not inside then
            add(info.enter, function()
                game:approach(entry.entity, entry.name, zone.radius * 0.5)
            end)
        end
    end

    -- A signal: scanned, or flown to where the sensors put it (not where it
    -- is: that is what the scan is for)
    if entry.signature then
        local SignalTracker = require("Modules.Sensors.SignalTracker")
        local key, estimate = entry.trackKey, entry.estimate
        if key then
            add("Scan", function()
                SignalTracker:select(game, key)
                if not SignalTracker.scanning then SignalTracker:toggleScan(game) end
            end, true, scanKey)
            add("Select signal", function() SignalTracker:select(game, key) end)
            add("Approach estimate", function() SignalTracker:approach(game, key) end)
        elseif estimate then
            local name = entry.name
            local arrival = entry.uncertainty and entry.uncertainty * Config.game.sensors.approach.arrival or nil
            add(entry.lead and "Approach last known place" or "Approach estimate", function()
                game:approachPoint(estimate, name, arrival)
            end)
        end
        add("Show on map", function() game:showOnMap(entry.entity, entry.name) end)
        return items
    end

    -- Show Scan only when there is still intel to uncover: unanalysed ships
    -- (cargo/fittings/bounty), unrevealed hideouts, or unanalysed anomalies.
    local SignalTracker = require("Modules.Sensors.SignalTracker")
    local canScan = false
    if entry.category == "ship" and entry.faction ~= "player" and entry.entity then
        local t = SignalTracker.tracks[SignalTracker.shipKey(entry.entity)]
        canScan = not (t and t.analysed)
    elseif entry.dock and entry.dock.hideout and not entry.dock.revealed then
        canScan = true
    elseif entry.anomaly and not entry.anomaly.analysed then
        local t = SignalTracker.tracks["anomaly:" .. tostring(entry.anomaly.key)]
        canScan = not (t and t.analysed)
    end
    if canScan then
        add("Scan", function()
            if SignalTracker:selectEntity(game, entry.entity) and not SignalTracker.scanning then
                SignalTracker:toggleScan(game)
            end
        end, true, scanKey)
    end

    if same(game.lookingAt, entry.entity) then
        add("Stop looking", function() game:lookAtShip(true) end)
    else
        add("Look at", function() game:lookAt(entry.entity, entry.name) end)
    end

    if same(autopilotTarget(), entry.entity) then
        add("Stop autopilot", function()
            local AutoPilotSystem = require("Modules.Constructs.Systems.AutoPilotSystem")
            AutoPilotSystem:disengage(game.playerShip)
            game.arrivalAction = nil
        end)
    else
        add("Approach", function() game:approach(entry.entity, entry.name, entry.arrivalRange) end)
    end

    if entry.dock then
        local inRange = game:dockInRange()
        local here = inRange and same(inRange.entity, entry.entity)
        add(here and "Dock" or "Approach and dock", function() game:dockAt(entry.dock) end)
    elseif entry.gate then
        local near = game:gateInRange()
        local here = near and same(near.entity, entry.entity)
        add(here and "Jump" or "Approach and jump", function() game:jumpVia(entry.gate) end)
    elseif entry.anomaly then
        local UnstableAnomalies = require("Modules.Exploration.Managers.UnstableAnomalies")
        local near = UnstableAnomalies:inRange(game:shipPosition())
        if near and near == entry.anomaly then
            add("Enter anomaly", function() UnstableAnomalies:enter(game, entry.anomaly) end)
        else
            add("Approach anomaly", function() game:approach(entry.entity, entry.name) end)
        end
    end

    -- Planets and belts: an outpost from a kit the player has here, at the
    -- nearest free slot (on the stations' ring, or along the belt)
    if entry.kind == "Planet" or entry.kind == "Belt" then
        for _, option in ipairs(game:deployableKinds()) do
            add("Deploy " .. option.name, function()
                game:deployOutpost(option.kind, entry.entity, entry.name)
            end)
        end
    end

    add("Show on map", function() game:showOnMap(entry.entity, entry.name) end)
    return items
end

------------------------------------------------------------------------------
-- The panel
------------------------------------------------------------------------------

--- The filter buttons: one per category, with how many it holds, in rows
--- of CHIPS_PER_ROW so they all stay inside the panel. Click one to show or
--- hide its category; drag it onto another to take that one's place.
---@param modal boolean a question on screen has the mouse
local function drawFilters(modal)
    local mouse = Input:mouse()
    if modal then chipDrag = nil end
    if chipDrag and not chipDrag.moved then
        local p = mouse:position()
        if math.abs(p.x - chipDrag.x) + math.abs(p.y - chipDrag.y) > DRAG_START then
            chipDrag.moved = true
        end
    end
    local dragging = chipDrag and chipDrag.moved and chipDrag.category or nil
    local order = SystemOverview:getFilterOrder()
    local chipWidth = math.floor((WIDTH - 20 - CHIP_GAP * (CHIPS_PER_ROW - 1)) / CHIPS_PER_ROW)
    local over = nil

    Gui:beginVerticalContainer()
    Gui:setSpacing(CHIP_GAP)
    for rowStart = 1, #order, CHIPS_PER_ROW do
        Gui:beginHorizontalContainer()
        Gui:setSpacing(CHIP_GAP)
        for i = rowStart, math.min(#order, rowStart + CHIPS_PER_ROW - 1) do
            local category = order[i]
            local on = SystemOverview.filters[category]
            Gui:beginStackContainer()
            Gui:setFixedWidth(chipWidth)
            Gui:setPadding(4, 3)
            Gui:setClipping(true)
            local hover = Gui:isMouseOver(FocusType.Mouse)
            if hover then over = category end
            local held = dragging == category
            local dropTarget = dragging and hover and not held
            Gui:setBackgroundColor((dropTarget and ROW_SELECTED)
                or (hover and not dragging and ROW_HOVER)
                or (on and CHIP_ON) or CHIP_OFF)
            if held or dropTarget or on then
                Gui:setBorderWidth(1)
                Gui:setBorderColor(held and DIM or (dropTarget and ACCENT or C.tealSoft))
            end
            local chipFont = E.font(12)
            local chipText = string.format("%s %d", SystemOverview.CATEGORY_NAMES[category],
                SystemOverview.counts[category] or 0)
            Gui:text(E.truncate(chipText, chipFont, math.max(16, chipWidth - 8)), chipFont,
                (on and not held) and WHITE or DIM)
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
            Gui:endContainer()
            if hover and not modal and mouse:isPressed(MouseControl.Left) then
                local p = mouse:position()
                chipDrag = { category = category, x = p.x, y = p.y, moved = false }
            end
        end
        Gui:endContainer()
    end
    Gui:endContainer()

    -- Let go: a drop moves the button, a click toggles it
    if chipDrag and not mouse:isDown(MouseControl.Left) then
        if chipDrag.moved then
            if over and over ~= chipDrag.category then
                SystemOverview:moveFilter(chipDrag.category, over)
            end
        elseif over == chipDrag.category then
            SystemOverview:setFilter(chipDrag.category)
            scroll = 0
        end
        chipDrag = nil
    end
end

--- A column heading that sorts by its column when clicked.
---@param label string
---@param key string
---@param width number
---@param align integer|nil
local function heading(label, key, width, align)
    local active = SystemOverview.sortKey == key
    local arrow = active and (SystemOverview.sortDescending and " v" or " ^") or ""
    Gui:beginStackContainer()
    Gui:setFixedWidth(width)
    Gui:setChildrenAlignment(align or AlignHorizontal.Left, AlignVertical.Center)
    local hover = Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(hover and ROW_HOVER or NO_COLOR)
    Gui:text(string.upper(label) .. arrow, E.font(E.type.label, "medium"), active and WHITE or DIM)
    Gui:setAlignment(align or AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    if hover and Input:mouse():isPressed(MouseControl.Left) then
        SystemOverview:setSort(key)
        scroll = 0
    end
end

--- One row; returns the click it took, if any ("left" / "right").
---@param entry OverviewEntry
---@param apTarget Entity|nil
---@return string|nil
local function drawRow(entry, apTarget)
    local game = Meridian
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_HEIGHT)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    local hover = Gui:isMouseOver(FocusType.Mouse)
    local selected = same(SystemOverview.selected, entry.entity)
    local targeted = game:isTarget(entry.entity)
    Gui:setBackgroundColor((hover and ROW_HOVER) or (targeted and ROW_TARGET)
        or (selected and ROW_SELECTED) or NO_COLOR)

    -- What the player has pointed at it: weapons, the autopilot, the camera
    local marker = "  "
    if targeted then
        marker = game.attacking and "X " or "+ "
    elseif same(apTarget, entry.entity) then
        marker = "> "
    elseif same(game.lookingAt, entry.entity) then
        marker = "o "
    end
    local isHome = entry.category == "station" and game and game.isHomeEntity and game:isHomeEntity(entry.entity)
    local homeCol = C.accentHi
    Gui:beginStackContainer()
    Gui:setFixedWidth(COL_ICON)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    LineIcon.draw(CATEGORY_ICONS[entry.category] or "cargo", ICON,
        targeted and GOLD or (isHome and homeCol or colorOf(entry)))
    Gui:endContainer()
    nameCell(marker, entry, 28, COL_NAME,
        targeted and GOLD or (entry.hostile and HOSTILE or (isHome and homeCol or C.text)), 13)
    local kindLabel = isHome and "Home Station" or (entry.typeLabel or (entry.kind:sub(1, 1):upper() .. entry.kind:sub(2)))
    cell(kindLabel, COL_KIND, isHome and homeCol or DIM, E.type.caption)
    Gui:beginStackContainer()
    Gui:setFixedWidth(COL_DIST)
    Gui:text(UniverseScaleConfig:formatDistance(entry.distance), E.mono(12), GREY)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
    Gui:endContainer()

    if hover then
        if Input:mouse():isPressed(MouseControl.Right) then return "right" end
        if Input:mouse():isPressed(MouseControl.Left) then return "left" end
    end
    return nil
end

--- The knob's size and place on the track, in HUD pixels.
---@param total integer
---@param rows integer
---@return number trackHeight, number knob, number top
local function knobGeometry(total, rows)
    local trackHeight = rows * ROW_HEIGHT
    if total <= rows then return trackHeight, trackHeight, 0 end
    local knob = math.max(14, math.floor(trackHeight * rows / total))
    local top = math.floor((trackHeight - knob) * scroll / math.max(1, total - rows))
    return trackHeight, knob, top
end

--- One piece of the track; returns whether it was pressed this frame.
---@param height number
---@param color Color
---@param hoverColor Color
---@return boolean
local function trackPiece(height, color, hoverColor)
    Gui:beginStackContainer()
    Gui:setFixedSize(BAR_WIDTH, math.max(0, height))
    local hover = Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(hover and hoverColor or color)
    Gui:endContainer()
    return hover and Input:mouse():isPressed(MouseControl.Left)
end

--- The scroll bar beside the rows: a track the height of the rows shown and
--- a knob whose size and place are the share of the list in view. Drag the
--- knob to scroll; click the track above or below it for a page.
---
--- The track is three pieces -- above the knob, the knob, below it -- each
--- asking for the mouse, so where a click lands needs no screen coordinates.
---@param total integer
---@param rows integer
local function drawScrollbar(total, rows)
    local trackHeight, knob, top = knobGeometry(total, rows)
    Gui:beginVerticalContainer()
    Gui:setFixedSize(BAR_WIDTH, trackHeight)
    if total > rows then
        local dragging = drag ~= nil
        if trackPiece(top, BAR_BG, BAR_HOVER) then
            scroll = scroll - rows
        end
        if trackPiece(knob, dragging and BAR_KNOB_HELD or BAR_KNOB, BAR_KNOB_HELD) then
            drag = { y = Input:mouse():position().y, scroll = scroll }
        end
        if trackPiece(trackHeight - top - knob, BAR_BG, BAR_HOVER) then
            scroll = scroll + rows
        end
    end
    Gui:endContainer()
end

--- While the knob is held: the list follows the cursor, the knob's travel
--- standing for the whole list. Let go and the drag ends.
---@param total integer
---@param rows integer
---@param s number the HUD scale (the cursor moves in screen pixels)
local function followDrag(total, rows, s)
    if not drag then return end
    if not Input:mouse():isDown(MouseControl.Left) or total <= rows then
        drag = nil
        return
    end
    local trackHeight, knob = knobGeometry(total, rows)
    local travel = math.max(1, trackHeight - knob)
    local moved = (Input:mouse():position().y - drag.y) / s
    scroll = drag.scroll + math.floor(moved * (total - rows) / travel + 0.5)
end

--- Non-row vertical chrome height (design pixels) of the expanded overview panel.
---@param filterCount integer
---@param s number
---@return number
local function chromeHeight(filterCount, s)
    local bodyH = math.ceil(E.effectiveSize(E.type.body, s) * 1.35)
    local labelH = math.ceil(E.effectiveSize(E.type.label, s) * 1.35)
    local chipH = math.ceil(E.effectiveSize(12, s) * 1.35) + 8
    local filterRows = math.max(1, math.ceil(math.max(1, filterCount) / CHIPS_PER_ROW))
    local filtersH = filterRows * chipH + math.max(0, filterRows - 1) * CHIP_GAP
    -- vertical padding (24) + 4 section gaps (16) + heading + filters + column headers + footer + safety buffer (8)
    return 24 + 16 + bodyH + filtersH + labelH + labelH + 8
end

--- Compute the maximum visible rows that fit above any reserved bottom-right panel,
--- keeping at least `MIN_ROWS` (up to `maxRows`) so the scrollbar remains usable.
---@param maxRows integer
---@param filterCount integer
---@param s number
---@return integer
function OverviewPanel.computeVisibleRows(maxRows, filterCount, s)
    local availH = HudLanes.rightEdgeAvailableHeight(TOP_PAD, RIGHT_LANE_GAP, 28, s)
    local chromeH = chromeHeight(filterCount, s)
    local budgetRows = math.floor((availH - chromeH) / ROW_HEIGHT)
    local floorRows = math.min(MIN_ROWS, maxRows)
    if budgetRows < floorRows then
        return floorRows
    end
    if budgetRows > maxRows then
        return maxRows
    end
    return budgetRows
end

--- The overview in brief, always on screen: the nearest few entries (the
--- filters and the sort still apply), and the key that expands it. It takes
--- no clicks, so it never holds the mouse.
local BRIEF_ROWS = 7
local BRIEF_ROW_H = 21
drawBrief = function()
    local s = E.hudScale()
    local list = SystemOverview:visible()
    local availH = HudLanes.rightEdgeAvailableHeight(TOP_PAD, RIGHT_LANE_GAP, 28, s)
    local briefChrome = 26 + math.ceil(E.effectiveSize(E.type.body, s) * 1.35) + 10
    local briefRows = math.floor((availH - briefChrome) / BRIEF_ROW_H)
    if briefRows < 3 then briefRows = 3 end
    if briefRows > BRIEF_ROWS then briefRows = BRIEF_ROWS end
    local shown = math.min(#list, briefRows)

    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Top)
    Gui:setPaddingTop(TOP_PAD)
    Gui:beginStackContainer()
    Gui:setFixedWidth(306 + 20 + FADE + EDGE_PAD)
    E.fade("right", 306 + 20 + EDGE_PAD, FADE, 0.80)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
    Gui:setPaddingEx(10, 12, EDGE_PAD + 10, 14)
    Gui:setSpacing(3)
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(10)
    Gui:text("OVERVIEW", E.font(E.type.body, "medium"), WHITE)
    Gui:text(ControlsHelp.keyOf(GeneralActions.Overview) or "R", E.mono(E.type.mono), DIM)
    Gui:endContainer()
    E.gap(1, 4)
    for i = 1, shown do
        local entry = list[i]
        Gui:beginHorizontalContainer()
        nameCell("", entry, 24, 202, colorOf(entry), 12)
        cell(entry.distance and UniverseScaleConfig:formatDistance(entry.distance) or "",
            306 - 20 - 202, GREY, 12, AlignHorizontal.Right)
        Gui:endContainer()
    end
    if #list == 0 then cell("Nothing in range", 286, DIM, 12) end
    Gui:endContainer()
    local panelPos, panelSize = Gui:containerPos(), Gui:containerSize()
    local fallbackBottom = HudLanes.toWindowPx(TOP_PAD + briefChrome + math.max(1, shown) * BRIEF_ROW_H, s)
    local bottomY = (panelSize.y > 0) and (panelPos.y + panelSize.y) or fallbackBottom
    HudLanes.reserveTopRight(bottomY)
    local fallbackLeft = Window:width() - HudLanes.toWindowPx(306 + 20 + FADE + EDGE_PAD, s)
    local leftX = (panelSize.x > 0) and panelPos.x or fallbackLeft
    HudLanes.reserveRightEdge(leftX)
    Gui:endContainer()
    Gui:endContainer()
end

--- Open the context menu for an entry at a place on the screen (the
--- world's markers' right click: InteractMarkers).
---@param entry OverviewEntry
---@param x number screen pixels
---@param y number
function OverviewPanel.openMenu(entry, x, y)
    ---@type RichRef|nil
    local info = nil
    if entry.category == "ship" and not entry.signature then
        info = { kind = "ship", entity = entry.entity, name = entry.name }
    elseif entry.dock then
        info = { kind = "station", key = entry.dock.key, name = entry.name,
            systemId = Meridian and Meridian.currentSystemId or nil }
    elseif entry.gate and entry.gate.destination then
        info = { kind = "system", id = entry.gate.destination.id, name = entry.gate.destination.name }
    end
    ContextMenu.open(entry.name, function() return actionsFor(entry) end, {
        x = x, y = y, info = info,
        alive = function() return entry.entity:isValid() and not (Meridian and Meridian.docked) end,
    })
end

--- Whether the context menu is open.
---@return boolean
function OverviewPanel.menuOpen()
    return ContextMenu.isOpen()
end

--- Close the context menu (Escape). Returns whether one was open.
---@return boolean
function OverviewPanel.closeMenu()
    return ContextMenu.close()
end

--- The whole panel, and the menu over it.
function OverviewPanel.render()
    local game = Meridian
    if not (game and game.overviewAvailable and game:overviewAvailable() and game:isTravelGame()) then
        return
    end
    if not game:overviewShowing() then
        -- In brief: the nearest few, nothing to click (a menu opened from
        -- the world's markers still shows)
        drawBrief()
        return
    end

    local s = E.hudScale()
    local cfg = Config.game.overview
    local list = SystemOverview:visible()
    local filterCount = #SystemOverview:getFilterOrder()
    local maxRows = math.max(1, math.min(cfg.maxRows or 18, 16))
    local rows = OverviewPanel.computeVisibleRows(maxRows, filterCount, s)
    local total = #list
    -- A question on screen has the mouse: the list waits for it
    local modal = (game.confirmationShowing and game:confirmationShowing()) == true
    if modal then drag = nil end
    -- The wheel scrolls the list while the cursor is over the panel (last
    -- frame's answer: the panel has not been laid out yet this frame)
    if UIMouse.overPanel and not ContextMenu.isOpen() and not modal and not drag then
        local wheel = Input:mouse():value(MouseControl.ScrollY)
        if math.abs(wheel) > 0.001 then
            -- Notches, rounded away from zero symmetrically (floor(x - 0.5)
            -- would make one notch down two)
            local notches = wheel > 0 and math.floor(wheel + 0.5) or -math.floor(-wheel + 0.5)
            if notches == 0 then notches = wheel > 0 and 1 or -1 end
            scroll = scroll - notches * WHEEL_ROWS
        end
    end
    followDrag(total, rows, s)
    scroll = math.max(0, math.min(scroll, math.max(0, total - rows)))
    local apTarget = autopilotTarget()
    local clickedEntry, clickKind = nil, nil

    -- Symmetrical top-right placement opposite StatusPanel (clear above SensorHud target panel)
    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Top)
    Gui:setPaddingTop(TOP_PAD)

    Gui:beginStackContainer()
    Gui:setFixedWidth(WIDTH + FADE + EDGE_PAD)
    local overPanel = Gui:isMouseOver(FocusType.Scroll)
    E.fade("right", WIDTH + EDGE_PAD, FADE, 0.90)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
    Gui:setFixedWidth(WIDTH)
    Gui:setMarginEx(0, 0, EDGE_PAD, 0)
    Gui:setPadding(10, 12)
    Gui:setSpacing(4)

    -- Heading
    Gui:beginStackContainer()
    Gui:setFixedWidth(WIDTH - 20)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(10)
    Gui:text("OVERVIEW", E.font(E.type.body, "medium"), WHITE)
    Gui:text(ControlsHelp.keyOf(GeneralActions.Overview) or "R", E.mono(E.type.mono), DIM)
    Gui:endContainer()
    Gui:endContainer()

    drawFilters(modal)

    -- Column headings: click to sort
    Gui:beginHorizontalContainer()
    heading("  Name", "name", COL_ICON + COL_NAME)
    heading("Type", "type", COL_KIND)
    heading("Distance", "distance", COL_DIST, AlignHorizontal.Right)
    Gui:endContainer()

    -- The rows in view, with the scroll bar beside them
    Gui:beginHorizontalContainer()
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(COL_ICON + COL_NAME + COL_KIND + COL_DIST)
    for i = scroll + 1, math.min(total, scroll + rows) do
        local entry = list[i]
        local click = drawRow(entry, apTarget)
        if click then clickedEntry, clickKind = entry, click end
    end
    if total == 0 then
        cell("Nothing here matches the filters.", COL_ICON + COL_NAME + COL_KIND + COL_DIST, DIM, 13)
    end
    Gui:endContainer()
    box(4, 1, nil)
    drawScrollbar(total, rows)
    Gui:endContainer()
    -- A page click on the track may have gone past an end
    scroll = math.max(0, math.min(scroll, math.max(0, total - rows)))

    -- Where the list is, and what it leaves out
    ---@type string
    local baseFooter
    if total > rows then
        baseFooter = string.format("%d-%d of %d  ·  wheel or drag to scroll", scroll + 1, math.min(total, scroll + rows), total)
    else
        baseFooter = string.format("%d listed", total)
    end
    local footer = SystemOverview.filters.asteroid
        and (baseFooter .. string.format("  ·  asteroids within %s",
            UniverseScaleConfig:formatDistance(cfg.asteroidRange or 10)))
        or baseFooter
    cell(footer, WIDTH - 16, DIM, E.type.caption)

    Gui:endContainer()
    local panelPos, panelSize = Gui:containerPos(), Gui:containerSize()
    local shownRows = math.max(1, math.min(total, rows))
    local fallbackBottom = HudLanes.toWindowPx(TOP_PAD + chromeHeight(filterCount, s) + shownRows * ROW_HEIGHT, s)
    local bottomY = (panelSize.y > 0) and (panelPos.y + panelSize.y) or fallbackBottom
    HudLanes.reserveTopRight(bottomY)
    local fallbackLeft = Window:width() - HudLanes.toWindowPx(WIDTH + FADE + EDGE_PAD, s)
    local leftX = (panelSize.x > 0) and panelPos.x or fallbackLeft
    HudLanes.reserveRightEdge(leftX)
    Gui:endContainer()
    Gui:endContainer()

    -- The menu is drawn over everything, later (ContextMenu): last frame's
    -- answer to whether the cursor is on it
    local overMenu = ContextMenu.over
    -- A drag holds the mouse wherever the cursor wanders: the left button is
    -- also the fire button, and the cameras have no business with it either
    if overPanel or overMenu or drag ~= nil then UIMouse.claim() end

    -- Clicks: a press outside an open menu closes it; on a row it selects,
    -- doubles to approach, or opens the menu there
    local mouse = Input:mouse()
    if clickedEntry and not overMenu then
        SystemOverview.selected = clickedEntry.entity
        if clickKind == "right" then
            local pos = mouse:position()
            OverviewPanel.openMenu(clickedEntry, pos.x, pos.y)
        else
            local t = now()
            if same(lastClick.entity, clickedEntry.entity) and t - lastClick.time < DOUBLE_CLICK then
                lastClick.entity, lastClick.time = nil, -1
                game:approach(clickedEntry.entity, clickedEntry.name, clickedEntry.arrivalRange)
            else
                lastClick.entity, lastClick.time = clickedEntry.entity, t
            end
        end
    end
end

return OverviewPanel
