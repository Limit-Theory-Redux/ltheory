--- HmGui overlay panels for the Galaxy Map and System Map:
--- - Galaxy Map: top-left territory/hostility legend + top-center fleet strip +
---   bottom-left search & filter bar + right-edge scrollable system info card +
---   top-most right-click context menu
--- - System Map: top-left system legend + right-edge auto-sized/scrollable selected info card
---
--- All panels use EdgeStyle frosted glass chrome, Gui:setClipping(true),
--- EdgeStyle.truncate, live key bindings via ControlsHelp.keyOf, and record
--- their screen-space bounds onto map state each frame so MapLabels stays clear
--- and map pan/zoom/pick ignore pointer input inside overlay panels.
local UIMouse             = require("Input.UIMouse")
local ControlsHelp        = require("Input.ControlsHelp")
local GeneralActions      = require("Input.ActionBindings.GeneralActions")
local MapFrame            = require("UI.MapFrame")
local PoiIcons            = require("UI.PoiIcons")
local TextEntry           = require("UI.HmGui.Components.TextEntry")
local RichText            = require("UI.HmGui.Components.Hud.RichText")
local ScrollBar           = require("UI.HmGui.Components.ScrollBar")
local Sfx                 = require("Shared.Audio.Sfx")
local ItemTiers           = require("Shared.Definitions.ItemTiers")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Polities            = require("Modules.NPC.Polities")
local PlayerArmy          = require("Modules.NPC.PlayerArmy")
local Factions            = require("Modules.NPC.Factions")
local SystemSurveyLog     = require("Modules.Exploration.Managers.SystemSurveyLog")
local PhysicsComponents   = require("Modules.Physics.Components")
local GalaxyMap           = require("Modules.Navigation.Systems.GalaxyMap")
local Gatefire            = require("Modules.Navigation.Managers.Gatefire")
local Navigators          = require("Modules.Navigation.Managers.Navigators")
local PlayerWallet        = require("Modules.Economy.Managers.PlayerWallet")
local E                   = require("UI.HmGui.Styles.EdgeStyle")
local C                   = E.color

local MapOverlays = {}

local PANEL_BG           = E.alpha(C.panel, 0.92)
local PILL_SEL_BG        = E.alpha(C.teal, 0.28)
local PILL_HOV_BG        = E.alpha(C.teal, 0.14)
local FLEET_SEL_BG       = E.alpha(C.teal, 0.22)
local FLEET_HOV_BG       = E.alpha(C.teal, 0.14)
local FLEET_BORDER       = E.alpha(C.teal, 0.45)
local FLEET_HOST_SEL_BG  = E.alpha(C.hostile, 0.22)
local FLEET_HOST_HOV_BG  = E.alpha(C.hostile, 0.14)
local FLEET_HOST_BORDER  = E.alpha(C.hostile, 0.48)
local CLAIM_BG           = E.alpha(C.gold, 0.20)
local CLAIM_HOV_BG       = E.alpha(C.gold, 0.34)
local CLAIM_BORDER       = E.alpha(C.gold, 0.85)
local SEARCH_SELECT      = E.alpha(C.teal, 0.30)

local GALAXY_INFO_W      = 320
local SYSTEM_INFO_W      = 300
local LEGEND_W           = 204
local CONTEXT_MENU_W     = 248
local FLEET_PILL_MAX_W   = 220
local FLEET_PILL_MIN_W   = 148
local FLEET_PILL_H       = 28
local FLEET_PILL_GAP     = 8
local FLEET_MAX_PILLS    = 3
local PANEL_PAD_X        = 16
local PANEL_PAD_Y        = 14
local PANEL_GAP          = 16

local ARCHETYPE_LABEL = {
    tradeHub = "Trade Hub",
    refinery = "Refinery",
    shipyard = "Shipyard",
    outpost  = "Outpost",
    hideout  = "Hideout",
}

local KIND_LABEL = {
    ore     = "Ore",
    gas     = "Gas",
    solar   = "Solar",
    salvage = "Salvage",
}

---@type table<string, number>
local measuredBodyH = {}

---@type number|nil
local cachedPillMaxW = nil
---@type number|nil
local cachedPillScale = nil
---@type { id: string, label: string }[][]|nil
local cachedPillRows = nil

---@param pillFont Font
---@param maxInnerW number
---@param s number
---@param pillGap number
---@return { id: string, label: string }[][]
local function wrappedFilterPillRows(pillFont, maxInnerW, s, pillGap)
    if cachedPillRows and cachedPillMaxW == maxInnerW and cachedPillScale == s then
        return cachedPillRows
    end
    ---@type { id: string, label: string }[][]
    local rows = {}
    ---@type { id: string, label: string }[]
    local curRow = {}
    local curW = 0
    for _, pill in ipairs(GalaxyMap.FILTER_PILLS) do
        local pw = math.ceil(pillFont:getSize(pill.label).z) + 18
        if #curRow > 0 and curW + pillGap + pw > maxInnerW then
            rows[#rows + 1] = curRow
            curRow = { pill }
            curW = pw
        else
            curRow[#curRow + 1] = pill
            curW = (#curRow == 1) and pw or (curW + pillGap + pw)
        end
    end
    if #curRow > 0 then rows[#rows + 1] = curRow end
    cachedPillMaxW = maxInnerW
    cachedPillScale = s
    cachedPillRows = rows
    return rows
end

---@param key string
---@param needY number
---@param scale number
local function recordBodyHeight(key, needY, scale)
    if needY > 0 and scale > 0 then
        measuredBodyH[key] = math.ceil(needY / scale) + 2
    end
end

---@param rects { x: number, y: number, w: number, h: number }[]
local function recordCurrentContainer(rects)
    local pos, size = Gui:containerPos(), Gui:containerSize()
    if size.x > 0 and size.y > 0 then
        rects[#rects + 1] = { x = pos.x, y = pos.y, w = size.x, h = size.y }
    end
end

--- Begin a frosted EdgeStyle map panel with a 2px teal top accent strip.
--- Caller must call `endPanel(rects)` after adding content.
---@param width number|nil fixed width in design px (nil = auto-size)
---@param alignH AlignHorizontal
---@param alignV AlignVertical
---@return boolean over
local function beginPanel(width, alignH, alignV)
    Gui:beginVerticalContainer()
    if width then Gui:setFixedWidth(width) end
    Gui:setAlignment(alignH, alignV)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    local over = Gui:isMouseOver(FocusType.Scroll)
    Gui:setBackgroundColor(PANEL_BG)
    E.frost()
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.edge)
    Gui:setClipping(true)

    -- 2px teal top accent bar matching GalaxyMap's legend panel chrome
    Gui:beginStackContainer()
    Gui:setFixedHeight(2)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setBackgroundColor(C.teal)
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPadding(PANEL_PAD_X, PANEL_PAD_Y)
    Gui:setSpacing(6)
    return over
end

---@param rects { x: number, y: number, w: number, h: number }[]
local function endPanel(rects)
    Gui:endContainer() -- inner padded vertical container
    recordCurrentContainer(rects)
    Gui:endContainer() -- outer frosted panel
end

--- A single label + right-aligned mono value row with clipping and truncation.
---@param label string
---@param value string
---@param width number
---@param valueColor Color|nil
---@param labelColor Color|nil
local function kvRow(label, value, width, valueColor, labelColor)
    local valW = math.floor(width * 0.48)
    local lblW = math.max(40, width - valW - 6)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(width, 20)
    Gui:setSpacing(6)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.cell(label, lblW, E.font(12), labelColor or C.sub, AlignHorizontal.Left)
    E.cell(value, valW, E.mono(12), valueColor or C.text, AlignHorizontal.Right)
    Gui:endContainer()
end

--- A single left-truncated name + right-aligned mono tag row.
---@param name string
---@param tag string
---@param width number
---@param tagW number
---@param nameFont Font
---@param nameColor Color
---@param tagColor Color
local function itemTagRow(name, tag, width, tagW, nameFont, nameColor, tagColor)
    local nameW = math.max(40, width - tagW - 6)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(width, 20)
    Gui:setSpacing(6)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.cell(name, nameW, nameFont, nameColor, AlignHorizontal.Left)
    E.cell(tag, tagW, E.mono(12), tagColor, AlignHorizontal.Right)
    Gui:endContainer()
end

---@return string
local function autopilotKey()
    return ControlsHelp.keyOf(GeneralActions.AutoPilotToggle) or "N"
end

------------------------------------------------------------------------------
-- Galaxy Map Overlays
------------------------------------------------------------------------------

--- Top-left Galaxy Map territory & hostility legend with height cap so it never
--- collides with the bottom-left search & filter panel.
---@param state GalaxyMapState
---@param maxH number maximum total panel height in design pixels
---@param rects { x: number, y: number, w: number, h: number }[]
---@return boolean over
local function drawGalaxyLegend(state, maxH, rects)
    ---@type Polity[]
    local powers = {}
    for _, p in ipairs(Polities.list) do
        if Polities:heldBy(p.id) > 0 then powers[#powers + 1] = p end
    end

    ---@type table<integer, { name: string, color: number[] }>
    local levels = Config.game.hostility.levels
    local first = 1
    if levels[0] and state.galaxy then
        for _, system in ipairs(state.galaxy.systems) do
            if system.hostility == 0 then
                first = 0
                break
            end
        end
    end
    local hostCount = #levels - first + 1

    local innerW = LEGEND_W - PANEL_PAD_X * 2
    local chromeOverhead = 2 + PANEL_PAD_Y * 2
    local maxBodyH = math.max(60, maxH - chromeOverhead)
    local estBodyH = (#powers > 0 and (20 + #powers * 24 + 13) or 0) + (20 + hostCount * 24)
    local measureKey = "galaxyLegend:" .. tostring(#powers) .. ":" .. tostring(hostCount)
    local targetBodyH = measuredBodyH[measureKey] or estBodyH
    local bodyH = math.max(48, math.min(maxBodyH, targetBodyH))

    local over = beginPanel(LEGEND_W, AlignHorizontal.Left, AlignVertical.Top)

    local needY, paneScale = E.scrollPane("galaxyMapLegend", bodyH, function(contentW)
        local w = contentW or innerW
        if #powers > 0 then
            E.label("TERRITORY", C.teal)
            local countW = 36
            local nameW = math.max(40, w - 8 - 8 - countW - 6)
            for _, p in ipairs(powers) do
                Gui:beginHorizontalContainer()
                Gui:setFixedSize(w, 20)
                Gui:setSpacing(8)
                Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:beginStackContainer()
                Gui:setFixedSize(8, 8)
                Gui:setBackgroundColor(E.rgb(p.color, 1))
                Gui:endContainer()
                E.cell(p.short, nameW, E.font(12), C.sub, AlignHorizontal.Left)
                E.cell(tostring(Polities:heldBy(p.id)), countW, E.mono(12), C.text, AlignHorizontal.Right)
                Gui:endContainer()
            end
            E.gap(1, 2)
            E.hairline(w)
            E.gap(1, 2)
        end

        E.label("HOSTILITY", C.dim)
        local levelNameW = math.max(40, w - 8 - 8)
        for i = first, #levels do
            local level = levels[i]
            Gui:beginHorizontalContainer()
            Gui:setFixedSize(w, 20)
            Gui:setSpacing(8)
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:beginStackContainer()
            Gui:setFixedSize(8, 8)
            Gui:setBackgroundColor(E.rgb(level.color, 1))
            Gui:endContainer()
            E.cell(level.name, levelNameW, E.font(12), C.sub, AlignHorizontal.Left)
            Gui:endContainer()
        end
    end, {
        width = innerW,
        spacing = 4,
        over = over,
        resetKey = measureKey,
    })
    recordBodyHeight(measureKey, needY, paneScale)

    endPanel(rects)
    return over
end

--- Top-center live fleet telemetry strip positioned strictly inside the safe
--- horizontal space between the top-left legend and the right info card.
---@param state GalaxyMapState
---@param safeW number available horizontal design width between legend and info card
---@param leftOffset number left padding in design pixels clearing the legend
---@param rightOffset number right padding in design pixels clearing the info card
---@param interactive boolean
---@param rects { x: number, y: number, w: number, h: number }[]
---@return boolean over
local function drawGalaxyFleetStrip(state, safeW, leftOffset, rightOffset, interactive, rects)
    if safeW < 80 then return false end
    ---@type ArmyFleet[]
    local active = {}
    for _, f in ipairs(PlayerArmy.fleets) do
        if #f.ships > 0 then active[#active + 1] = f end
    end
    if #active == 0 then return false end

    local pillFont = E.mono(E.type.mono)
    local maxCandidate = math.min(FLEET_MAX_PILLS, #active)
    local shown = 1
    local pillW = math.min(FLEET_PILL_MAX_W, safeW)
    ---@type string|nil
    local overflowText = nil
    local overflowW = 0

    for k = maxCandidate, 1, -1 do
        local hidden = #active - k
        local ovTxt = hidden > 0 and string.format("+%d", hidden) or nil
        local ovW = ovTxt and math.max(38, math.ceil(pillFont:getSize(ovTxt).z) + 18) or 0
        local reserve = ovW > 0 and (ovW + FLEET_PILL_GAP) or 0
        local avail = safeW - reserve - (k - 1) * FLEET_PILL_GAP
        if avail >= k * FLEET_PILL_MIN_W or k == 1 then
            shown = k
            pillW = math.max(64, math.min(FLEET_PILL_MAX_W, math.floor(avail / k)))
            overflowText = ovTxt
            overflowW = ovW
            break
        end
    end

    local galaxy = state.galaxy
    local selected = PlayerArmy:selectedFleet()
    ---@type integer|nil
    local clickedFleetId = nil

    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPaddingEx(leftOffset, 0, rightOffset, 0)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Top)

    Gui:beginHorizontalContainer()
    Gui:setSpacing(FLEET_PILL_GAP)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    local over = Gui:isMouseOver(FocusType.Scroll)

    for i = 1, shown do
        local f = active[i]
        local isSel = selected ~= nil and selected.id == f.id
        local hostile = (f.order == "invade" or f.order == "raid")

        local destId = (f.route and #f.route > 0) and (f.targetSystemId or f.route[#f.route]) or f.systemId
        local sName = galaxy and galaxy.systems[destId] and galaxy.systems[destId].name or ("Sys " .. tostring(destId))
        local eta = ""
        if f.route and #f.route > 0 then
            local secs = math.max(1, math.floor((#f.route - (f.legProgress or 0)) * PlayerArmy.JUMP_TIME + 0.5))
            eta = string.format(" (%ds)", secs)
        end
        local rawLbl = string.format("%s · %s %s%s", f.name, f.order:upper(), sName, eta)
        local lbl = E.truncate(rawLbl, pillFont, math.max(24, pillW - 16))

        Gui:beginStackContainer()
        Gui:setFixedSize(pillW, FLEET_PILL_H)
        Gui:setPadding(8, 0)
        Gui:setClipping(true)
        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
        local hover = interactive and Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered()
        if hostile then
            Gui:setBackgroundColor(isSel and FLEET_HOST_SEL_BG or (hover and FLEET_HOST_HOV_BG or PANEL_BG))
            Gui:setBorderColor(isSel and C.hostile or (hover and C.hostile or FLEET_HOST_BORDER))
        else
            Gui:setBackgroundColor(isSel and FLEET_SEL_BG or (hover and FLEET_HOV_BG or PANEL_BG))
            Gui:setBorderColor(isSel and C.teal or (hover and C.teal or FLEET_BORDER))
        end
        E.frost()
        Gui:setBorderWidth(1)
        Gui:text(lbl, pillFont, isSel and C.text or (hostile and C.hostile or C.teal))
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()

        if hover and Input:mouse():isPressed(MouseControl.Left) then
            clickedFleetId = f.id
        end
    end

    if overflowText and overflowW > 0 then
        Gui:beginStackContainer()
        Gui:setFixedSize(overflowW, FLEET_PILL_H)
        Gui:setPadding(8, 0)
        Gui:setClipping(true)
        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:setBackgroundColor(PANEL_BG)
        E.frost()
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.edge)
        Gui:text(overflowText, pillFont, C.sub)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
    end

    recordCurrentContainer(rects)
    Gui:endContainer() -- horizontal pill strip
    Gui:endContainer() -- safe-zone centering wrapper

    if clickedFleetId then
        Sfx.play("ui_click", 0.65)
        PlayerArmy.selectedFleetId = clickedFleetId
    end
    return over
end

--- Top-most Galaxy Map right-click context menu rendered in its own HmGui layer
--- clamped to the viewport so it always paints above all other map overlays.
---@param state GalaxyMapState
---@param s number HUD scale
---@param interactive boolean
---@param rects { x: number, y: number, w: number, h: number }[]
---@return boolean over
local function drawGalaxyContextMenu(state, s, interactive, rects)
    local menu = state.contextMenu
    if not menu then return false end
    local title, entries = GalaxyMap:buildContextMenuEntries(state)
    if not title or not entries then return false end

    local headerH = 26
    local itemH = 26
    local padX = 6
    local padY = 6
    local menuW = CONTEXT_MENU_W
    local estH = (2 + padY * 2 + headerH + 7 + #entries * itemH) * s
    local winW, winH = Window:width(), Window:height()
    local mx = math.max(8, math.min(winW - menuW * s - 8, menu.x + 4))
    local my = math.max(8, math.min(winH - estH - 8, menu.y + 4))

    local headerFont = E.font(13, "medium")
    local itemFont = E.font(12, "medium")
    ---@type GalaxyMapContextEntry|nil
    local clickedEntry = nil

    Gui:beginLayerAtPos(Vec2f(mx, my))
    Gui:beginVerticalContainer()
    Gui:setScale(s)
    Gui:setFixedWidth(menuW)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    local over = Gui:isMouseOver(FocusType.Scroll)
    Gui:setBackgroundColor(C.bgSolid)
    E.frost()
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.edgeBright)
    Gui:setClipping(true)

    -- 2px teal top accent bar matching other map overlays
    Gui:beginStackContainer()
    Gui:setFixedHeight(2)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setBackgroundColor(C.teal)
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPadding(padX, padY)
    Gui:setSpacing(2)

    local rowW = menuW - padX * 2
    Gui:beginStackContainer()
    Gui:setFixedSize(rowW, headerH)
    Gui:setPadding(6, 0)
    Gui:setClipping(true)
    Gui:text(E.truncate(title, headerFont, math.max(24, rowW - 12)), headerFont, C.teal)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()

    E.hairline(rowW)

    for _, entry in ipairs(entries) do
        Gui:beginStackContainer()
        Gui:setFixedSize(rowW, itemH)
        Gui:setPadding(6, 0)
        Gui:setClipping(true)
        local hover = interactive and entry.enabled and Gui:isMouseOver(FocusType.Mouse)
        Gui:setBackgroundColor(hover and PILL_SEL_BG or C.none)
        Gui:text(
            E.truncate(entry.label, itemFont, math.max(24, rowW - 12)),
            itemFont,
            entry.enabled and (hover and C.textBright or C.text) or C.disabled
        )
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        if hover and Input:mouse():isPressed(MouseControl.Left) then
            clickedEntry = entry
        end
    end

    Gui:endContainer() -- inner padded container
    recordCurrentContainer(rects)
    Gui:endContainer() -- outer context menu container
    Gui:endLayer()

    local mouse = Input:mouse()
    if clickedEntry then
        state.contextMenu = nil
        clickedEntry.action()
    elseif interactive and not over
        and (mouse:isPressed(MouseControl.Left) or mouse:isPressed(MouseControl.Right))
    then
        state.contextMenu = nil
    end

    return over
end

--- Unified search box + filter pills panel anchored bottom-left above MapFrame controls.
---@param state GalaxyMapState
---@param s number HUD scale
---@param maxInnerW number max inner width in design pixels before wrapping pills
---@param interactive boolean
---@param rects { x: number, y: number, w: number, h: number }[]
---@return boolean over
local function drawGalaxySearchAndFilters(state, s, maxInnerW, interactive, rects)
    local over = beginPanel(nil, AlignHorizontal.Left, AlignVertical.Bottom)

    -- Row 1: search input + active match count
    Gui:beginHorizontalContainer()
    Gui:setSpacing(12)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    TextEntry.search(GalaxyMap.SEARCH_ID, {
        width = 246,
        height = 26,
        hint = "Search resource or system...",
        font = E.font(12, nil, s),
        size = E.effectiveSize(12, s),
        pad = 10,
        colors = {
            box = C.bgDeep,
            edge = C.edge,
            edgeOn = C.teal,
            hint = C.dim,
            text = C.text,
            select = SEARCH_SELECT,
            cross = C.dim,
            crossOn = C.text,
        },
        onTyped = Sfx.tick,
    })
    if state.filterActive then
        local countTxt = string.format("%d / %d systems", state.filterMatchCount, state.filterTotalSystems)
        local countCol = state.filterMatchCount > 0 and C.gold or C.error
        Gui:text(countTxt, E.mono(12), countCol)
    end
    Gui:endContainer()

    -- Row 2+: all seven FILTER_PILLS, wrapping cleanly if available width is tight
    local pillFont = E.font(12, "medium", s)
    local pillGap = 6
    local active = state.filter or "all"
    local rows = wrappedFilterPillRows(pillFont, maxInnerW, s, pillGap)

    ---@type string|nil
    local clickedId = nil
    for _, rowPills in ipairs(rows) do
        Gui:beginHorizontalContainer()
        Gui:setSpacing(pillGap)
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        for _, pill in ipairs(rowPills) do
            local isSel = (active == pill.id)
            Gui:beginStackContainer()
            Gui:setPadding(9, 4)
            Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
            local pillHover = interactive and Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered()
            Gui:setBackgroundColor(isSel and PILL_SEL_BG or (pillHover and PILL_HOV_BG or C.bgDeep))
            Gui:setBorderWidth(1)
            Gui:setBorderColor(isSel and C.teal or (pillHover and C.edgeBright or C.edge))
            Gui:text(pill.label, pillFont, (isSel or pillHover) and C.text or C.sub)
            Gui:endContainer()
            if pillHover and Input:mouse():isPressed(MouseControl.Left) then
                clickedId = pill.id
            end
        end
        Gui:endContainer()
    end

    endPanel(rects)

    if clickedId then
        Sfx.play("ui_click", 0.6)
        state.filter = clickedId
    end
    return over
end

--- Right-hand Galaxy Map system info card with fixed header, scrollable body, and fixed footer.
---@param state GalaxyMapState
---@param availH number available height in design pixels between top and bottom bars
---@param interactive boolean
---@param rects { x: number, y: number, w: number, h: number }[]
---@return boolean over
local function drawGalaxyInfoPanel(state, availH, interactive, rects)
    local galaxy = state.galaxy
    local id, system, previewing, route = GalaxyMap:resolveInfoTarget(state)
    if not id or not system or not galaxy then return false end
    local survey = SystemSurveyLog:get(id)
    local isVisited = state.visited[id] or (survey and survey.visited) or (id == state.currentId)
    local stations = SystemSurveyLog:stationsIn(id)
    local resources = SystemSurveyLog:resourcesIn(id)
    local obsFactions = SystemSurveyLog:factionsIn(id)
    local salvageSites = SystemSurveyLog:salvageSitesIn(id)
    local canClaim = GalaxyMap:isClaimable(id)
    local hasDestBtn = route ~= nil and id ~= state.currentId
    local innerW = GALAXY_INFO_W - PANEL_PAD_X * 2

    local level = GalaxyMap:hostilityOf(system)
    local held, heldColor = Polities:describe(id)
    local shares = Polities:sharesOf(id)
    local sharesLine = Polities:sharesLine(id, 3)

    -- Estimate fixed header & footer heights so the scroll pane fits cleanly inside availH
    local headerEst = 54
        + (level and 24 or 0)
        + (held and 22 or 0)
        + 36 -- share bar + shares line
        + (#obsFactions > 0 and 22 or 0)
        + 12 -- hairline + spacing
    local footerEst = 0
    if canClaim then footerEst = footerEst + 42 end
    if hasDestBtn then footerEst = footerEst + 44 end
    if footerEst > 0 then footerEst = footerEst + 10 end

    local chromeOverhead = PANEL_PAD_Y * 2 + 16
    local maxBodyH = math.max(96, availH - headerEst - footerEst - chromeOverhead)

    local estBodyH = 24 * 4 -- route / links rows
        + 32 + math.max(1, #stations) * 24
        + 32 + math.max(1, #resources) * 24
        + (#salvageSites > 0 and (32 + #salvageSites * 24) or 0)
    local measureKey = "galaxy:" .. tostring(id)
    local targetBodyH = measuredBodyH[measureKey] or estBodyH
    local bodyH = math.max(60, math.min(maxBodyH, targetBodyH))

    local over = beginPanel(GALAXY_INFO_W, AlignHorizontal.Right, AlignVertical.Top)

    -- Header: kicker + visited badge
    local kicker = previewing and "SYSTEM" or (state.selectedId and "SELECTED" or "COURSE")
    Gui:beginStackContainer()
    Gui:setFixedSize(innerW, 18)
    Gui:text(kicker, E.font(12, "medium"), C.teal)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:text(isVisited and "VISITED" or "UNCHARTED", E.mono(12), isVisited and C.teal or C.dim)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()

    -- System name (truncated)
    local titleFont = E.font(20, "medium")
    Gui:text(E.truncate(system.name or "Unknown", titleFont, innerW), titleFont, C.text)

    -- Hostility
    if level and level.name then
        Gui:beginHorizontalContainer()
        Gui:setSpacing(8)
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:beginStackContainer()
        Gui:setFixedSize(8, 8)
        Gui:setBackgroundColor(level.color and E.rgb(level.color, 1) or C.teal)
        Gui:endContainer()
        E.cell(level.name, innerW - 16, E.font(13), C.sub, AlignHorizontal.Left)
        Gui:endContainer()
    end

    -- Owner / polity description
    if held then
        E.cell(held, innerW, E.font(12), heldColor and E.rgb(heldColor, 1) or C.dim, AlignHorizontal.Left)
    end

    -- Contest share bar + top shares line
    if #shares > 0 then
        Gui:beginHorizontalContainer()
        Gui:setFixedSize(innerW, 5)
        Gui:setBackgroundColor(C.track)
        local used = 0
        for i, sh in ipairs(shares) do
            local sw = i == #shares and (innerW - used) or math.floor(innerW * sh.share + 0.5)
            local _, col = Polities:holderName(sh.id)
            if sw > 0 then
                Gui:beginStackContainer()
                Gui:setFixedSize(sw, 5)
                Gui:setBackgroundColor(E.rgb(col, sh.id == Polities.PLAYER and 1 or 0.7))
                Gui:endContainer()
            end
            used = used + sw
        end
        Gui:endContainer()
    end
    if sharesLine and sharesLine ~= "" then
        E.cell(sharesLine, innerW, E.font(12), C.sub, AlignHorizontal.Left)
    end

    -- Observed factions
    if #obsFactions > 0 then
        ---@type string[]
        local fnames = {}
        for _, fid in ipairs(obsFactions) do
            fnames[#fnames + 1] = Factions.name(fid)
        end
        E.cell("Factions: " .. table.concat(fnames, ", "), innerW, E.font(12), C.sub, AlignHorizontal.Left)
    end

    E.hairline(innerW)

    -- Scrollable body: route metrics, stations, logged resources, salvage sites
    local systems = galaxy.systems
    local needY, paneScale = E.scrollPane("galaxyMapInfo", bodyH, function(contentW)
        local w = contentW or innerW
        local here = systems[state.currentId]
        if id == state.currentId then
            Gui:text("You are here", E.font(12), C.teal)
        elseif not route or not here then
            Gui:text("No gate route", E.font(12), C.dim)
        else
            local dx = system.position.x - here.position.x
            local dy = system.position.y - here.position.y
            local dz = system.position.z - here.position.z
            kvRow("Distance", UniverseScaleConfig:formatDistance(math.sqrt(dx * dx + dy * dy + dz * dz)), w)
            kvRow("Jumps", tostring(#route), w)
            ---@type integer|nil
            local worst = nil
            for _, rid in ipairs(route) do
                local rsys = systems[rid]
                local h = rsys and rsys.hostility
                if h and (not worst or h > worst) then worst = h end
            end
            local worstLevel = worst and Config.game.hostility.levels[worst]
            if worstLevel and worstLevel.name and #route > 1 then
                kvRow("Worst stop", worstLevel.name, w, worstLevel.color and E.rgb(worstLevel.color, 1) or C.text)
            end
            -- What the gates on the way ask of the ship you fly
            local pilot = Meridian
            local tolls, refusedAt = Gatefire.routeTolls(state.currentId, route,
                pilot and pilot.playerHullClass and pilot:playerHullClass() or nil, Navigators.licensed())
            kvRow("Tolls", tolls > 0 and PlayerWallet.format(tolls) or "None", w)
            if refusedAt and systems[refusedAt] then
                E.cell("The gate at " .. systems[refusedAt].name .. " won't take you now", w, E.font(12), C.gold,
                    AlignHorizontal.Left)
            end
        end
        kvRow("Gate links", tostring(#system.links), w)

        -- Jump drive line (capitals)
        local game = Meridian
        ---@type string|nil, number[]|nil
        local driveText, driveColor = nil, nil
        if game and game.jumpDriveLine then driveText, driveColor = game:jumpDriveLine(id) end
        if driveText then
            E.cell(driveText, w, E.font(12), driveColor and E.rgb(driveColor, 1) or C.dim, AlignHorizontal.Left)
        end

        -- Stations
        E.gap(1, 4)
        E.hairline(w)
        E.label("STATIONS", C.dim)
        if not isVisited and #stations == 0 then
            Gui:text("Uncharted — visit system to scan", E.font(12), C.dim)
        elseif #stations == 0 then
            Gui:text("No stations recorded", E.font(12), C.dim)
        else
            for _, st in ipairs(stations) do
                local tag = st.archetype and ARCHETYPE_LABEL[st.archetype] or (st.hideout and "Hideout" or "Station")
                itemTagRow(st.name or "Station", tag, w, 78, E.font(12), C.text, C.dim)
            end
        end

        -- Logged Resources
        E.gap(1, 4)
        E.hairline(w)
        E.label("LOGGED RESOURCES", C.dim)
        if #resources == 0 then
            Gui:text(isVisited and "No resources logged yet" or "Uncharted — harvest to log", E.font(12), C.dim)
        else
            for _, r in ipairs(resources) do
                local col = ItemTiers.colorOf(r.item) or C.text
                local tag = KIND_LABEL[r.kind] or r.kind
                local rightTxt = r.count > 0 and string.format("%s · %d", tag, r.count) or tag
                itemTagRow(r.item.displayName or "Resource", rightTxt, w, 92, E.font(12, "medium"), col, C.sub)
            end
        end

        -- Discovered Salvage Sites
        if #salvageSites > 0 then
            E.gap(1, 4)
            E.hairline(w)
            E.label(string.format("SALVAGE SITES (%d)", #salvageSites), C.dim)
            for _, site in ipairs(salvageSites) do
                local rightTxt = site.cleared and "Cleared" or string.format("T%d", site.tier or 1)
                itemTagRow(site.name or "Salvage Site", rightTxt, w, 68, E.font(12),
                    site.cleared and C.dim or C.text, site.cleared and C.dim or C.teal)
            end
        end
    end, {
        width = innerW,
        spacing = 4,
        over = over,
        resetKey = measureKey,
    })
    recordBodyHeight(measureKey, needY, paneScale)

    -- Fixed footer actions (always visible, never scrolled off-screen)
    local claimClicked = false
    local destClicked = false
    if canClaim or hasDestBtn then
        E.hairline(innerW)
    end
    if canClaim then
        local PlayerFaction = require("Modules.NPC.PlayerFaction")
        local claimLbl = string.format("CLAIM SYSTEM  (%s)", PlayerWallet.format(PlayerFaction:claimCost(id)))
        Gui:beginStackContainer()
        Gui:setFixedWidth(innerW)
        Gui:setPadding(12, 7)
        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
        local hover = interactive and Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered()
        Gui:setBackgroundColor(hover and CLAIM_HOV_BG or CLAIM_BG)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(hover and C.gold or CLAIM_BORDER)
        Gui:text(E.truncate(claimLbl, E.font(12, "medium"), innerW - 16), E.font(12, "medium"), C.text)
        Gui:endContainer()
        if hover and Input:mouse():isPressed(MouseControl.Left) then claimClicked = true end
    end
    if hasDestBtn then
        local destLabel = string.format("SET DESTINATION  (%s)", autopilotKey())
        if E.button(destLabel, innerW, true, interactive) then
            destClicked = true
        end
    end

    endPanel(rects)

    if claimClicked then
        GalaxyMap:claimSystem(state, id)
    elseif destClicked then
        GalaxyMap:setDestination(state, route)
    end
    return over
end

------------------------------------------------------------------------------
-- System Map Overlays
------------------------------------------------------------------------------

--- Top-left System Map legend panel matching Galaxy Map's EdgeStyle glass chrome.
---@param state SystemMapState
---@param rects { x: number, y: number, w: number, h: number }[]
---@return boolean over
local function drawSystemLegend(state, rects)
    local planets, belts, stations, gates = 0, 0, 0, 0
    for _, e in ipairs(state.entities) do
        if e.isPlanet then planets = planets + 1
        elseif e.isBelt and not e.isRing then belts = belts + 1
        elseif e.isStation then stations = stations + 1
        elseif e.isGate then gates = gates + 1 end
    end

    local innerW = LEGEND_W - PANEL_PAD_X * 2
    local over = beginPanel(LEGEND_W, AlignHorizontal.Left, AlignVertical.Top)

    E.label("IN THIS SYSTEM", C.teal)
    kvRow("Planets", tostring(planets), innerW)
    kvRow("Belts", tostring(belts), innerW)
    kvRow("Stations", tostring(stations), innerW)
    kvRow("Gates", tostring(gates), innerW)

    E.hairline(innerW)

    for _, row in ipairs({
        { "planet-rocky", "Rocky" },
        { "planet-giant", "Giant" },
        { "planet-exotic", "Exotic" },
    }) do
        local col = PoiIcons.COLORS[row[1]]
        Gui:beginHorizontalContainer()
        Gui:setFixedSize(innerW, 20)
        Gui:setSpacing(10)
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:beginStackContainer()
        Gui:setFixedSize(9, 9)
        Gui:setBackgroundColor(col and E.rgb(col, 1) or C.sub)
        Gui:endContainer()
        Gui:text(row[2], E.font(12), C.sub)
        Gui:endContainer()
    end

    Gui:text("Schematic, not to scale", E.font(12), C.dim)

    endPanel(rects)
    return over
end

--- Right-hand System Map selected entity info card with auto-sizing, clipping,
--- wrapped planet blurbs, scrollable body when tall, and live autopilot keycap.
---@param state SystemMapState
---@param availH number available height in design pixels between top and bottom bars
---@param rects { x: number, y: number, w: number, h: number }[]
---@return boolean over
local function drawSystemSelectedInfo(state, availH, rects)
    local entry = state.selected
    if not entry then return false end

    local Planets = require("Modules.CelestialObjects.Managers.Planets")
    local planet = entry.isPlanet and entry.entity or nil
    local kind = entry.isStar and "Star" or entry.isMoon and "Moon"
        or entry.isPlanet and (Planets.className(planet) or "Planet")
        or entry.isRing and "Ring" or entry.isBelt and "Asteroid belt" or entry.isStation and "Station"
        or entry.isGate and "Jump gate" or "Object"
    local about = planet and Planets.about(planet) or nil

    ---@type { [1]: string, [2]: string }[]
    local rows = {}
    if state.shipEntity then
        local shipRb = state.shipEntity:get(PhysicsComponents.RigidBody)
        if shipRb and shipRb:getRigidBody() then
            rows[#rows + 1] = {
                "Distance",
                UniverseScaleConfig:formatDistance(shipRb:getRigidBody():getPos():distance(entry.pos)),
            }
        end
    end
    if entry.scale and entry.scale > 0 then
        rows[#rows + 1] = { "Radius", UniverseScaleConfig:formatDistance(entry.scale) }
    end
    if entry.orbitRadius and entry.orbitRadius > 0 then
        rows[#rows + 1] = { "Orbit", UniverseScaleConfig:formatDistance(entry.orbitRadius) }
    end
    local deposit = planet and Planets.deposit(planet)
        or entry.isMoon and entry.entity and require("Modules.CelestialObjects.Managers.Moons").deposit(entry.entity)
        or nil
    if deposit then rows[#rows + 1] = { "Deposit", deposit.item } end

    local innerW = SYSTEM_INFO_W - PANEL_PAD_X * 2
    local headerEst = 78
    local footerEst = 38
    local chromeOverhead = PANEL_PAD_Y * 2 + 16
    local maxBodyH = math.max(80, availH - headerEst - footerEst - chromeOverhead)
    local estBodyH = (about and 56 or 0) + #rows * 26 + 12
    local measureKey = "sys:" .. tostring(entry.entity)
    local targetBodyH = measuredBodyH[measureKey] or estBodyH
    local bodyH = math.max(36, math.min(maxBodyH, targetBodyH))

    local over = beginPanel(SYSTEM_INFO_W, AlignHorizontal.Right, AlignVertical.Top)

    -- Fixed Header
    E.label("SELECTED", C.teal)
    local titleFont = E.font(20, "medium")
    Gui:text(E.truncate(entry.label or "", titleFont, innerW), titleFont, C.text)
    E.cell(kind, innerW, E.font(13), planet and Planets.isExotic(planet) and C.teal or C.dim, AlignHorizontal.Left)
    E.hairline(innerW)

    -- Auto-sized / scrollable body
    local needY, paneScale = E.scrollPane("systemMapInfo", bodyH, function(contentW)
        local w = contentW or innerW
        if about and about ~= "" then
            RichText.paragraph(about, "Roboto", E.effectiveSize(12), C.sub, w)
            E.gap(1, 4)
        end
        for _, row in ipairs(rows) do
            kvRow(row[1], row[2], w)
        end
    end, {
        width = innerW,
        spacing = 4,
        over = over,
        resetKey = measureKey,
    })
    recordBodyHeight(measureKey, needY, paneScale)

    -- Fixed Footer with live autopilot key binding
    E.hairline(innerW)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.keycap(autopilotKey())
    Gui:text("autopilot", E.font(12), C.dim)
    Gui:endContainer()

    endPanel(rects)
    return over
end

------------------------------------------------------------------------------
-- Public entry point
------------------------------------------------------------------------------

---@param state GalaxyMapState|SystemMapState
---@param rects { x: number, y: number, w: number, h: number }[]
local function setOverlayRects(state, rects)
    state.overlayRects = rects
end

--- Render HmGui overlay panels for whichever map (System or Galaxy) is open.
function MapOverlays.render()
    local game = Meridian
    if not game or game:isPaused() then return end
    local mode = game:getMapMode()
    if mode ~= 1 and mode ~= 2 then return end

    local s = E.hudScale()
    local winW, winH = Window:width(), Window:height()
    local topH = MapFrame.topBarHeight(s)
    local bottomH = MapFrame.bottomBarHeight(s)
    local topPad = math.ceil(topH / s) + 16
    local bottomPad = math.ceil(bottomH / s)
    local sidePad = math.ceil(24 / s)
    local availH = math.max(160, math.floor(winH / s) - topPad - bottomPad)
    local interactive = not (game.confirmationShowing and game:confirmationShowing())

    ---@type { x: number, y: number, w: number, h: number }[]
    local rects = {}
    local anyOver = false

    Gui:beginLayer()
    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPaddingEx(sidePad, topPad, sidePad, bottomPad)

    if mode == 2 then
        local state = game.galaxyMapState
        if state and state.enabled then
            local innerWinW = math.floor(winW / s) - sidePad * 2
            local panelInteractive = interactive and (state.contextMenu == nil)
            local maxSearchInnerW = math.max(260, innerWinW - GALAXY_INFO_W - 24 - PANEL_PAD_X * 2)
            local pillRows = wrappedFilterPillRows(E.font(12, "medium", s), maxSearchInnerW, s, 6)
            local searchReserveH = (2 + PANEL_PAD_Y * 2) + 26 + 6
                + #pillRows * 26 + math.max(0, #pillRows - 1) * 6 + PANEL_GAP
            local maxLegendH = math.max(100, availH - searchReserveH)
            local fleetLeftOffset = LEGEND_W + PANEL_GAP
            local fleetRightOffset = GALAXY_INFO_W + PANEL_GAP
            local safeFleetW = math.max(0, innerWinW - fleetLeftOffset - fleetRightOffset)

            if drawGalaxyLegend(state, maxLegendH, rects) then
                anyOver = true
            end
            if drawGalaxyFleetStrip(state, safeFleetW, fleetLeftOffset, fleetRightOffset, panelInteractive, rects) then
                anyOver = true
            end
            if drawGalaxySearchAndFilters(state, s, maxSearchInnerW, panelInteractive, rects) then
                anyOver = true
            end
            if drawGalaxyInfoPanel(state, availH, panelInteractive, rects) then
                anyOver = true
            end
        end
    elseif mode == 1 then
        local state = game.mapState
        if state and state.enabled then
            if drawSystemLegend(state, rects) then
                anyOver = true
            end
            if drawSystemSelectedInfo(state, availH, rects) then
                anyOver = true
            end
            setOverlayRects(state, rects)
        end
    end

    Gui:endContainer()
    Gui:endLayer()

    -- Dedicated top-most layer for the Galaxy Map right-click context menu so
    -- it always paints above the legend, fleet strip, search bar, and info card.
    if mode == 2 then
        local state = game.galaxyMapState
        if state and state.enabled then
            if drawGalaxyContextMenu(state, s, interactive, rects) then
                anyOver = true
            end
            setOverlayRects(state, rects)
        end
    end

    if anyOver then UIMouse.claim() end
end

return MapOverlays
