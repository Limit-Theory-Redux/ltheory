local DrawEx = require("UI.DrawEx")
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
local MapLabels = require("UI.MapLabels")
local MapFrame = require("UI.MapFrame")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local Polities = require("Modules.NPC.Polities")
local Relief = require("Modules.Economy.Managers.Relief")
local Factions = require("Modules.NPC.Factions")
local SystemSurveyLog = require("Modules.Exploration.Managers.SystemSurveyLog")
local ItemTiers = require("Shared.Definitions.ItemTiers")
local Copy = require("Shared.Copy")
local Sfx = require("Shared.Audio.Sfx")
local TextEntry = require("UI.HmGui.Components.TextEntry")
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")

-- The search box's TextEntry id
local SEARCH_ID = "galaxyMap"

--- Galaxy Map: the galaxy's star systems from above (universe X/Z) and the
--- jump-gate links between them. Each system sits in a disc of its owner's
--- colour (a realm's or a pirate clan's, Modules/NPC/Polities.lua), the
--- links inside one territory in that colour too. Click or hover a system to
--- inspect its factions, stations, and logged resources; right-click for
--- navigation actions (Set Destination, Jump Drive, Clear Course).
---A clickable rectangle the map drew this frame.
---@class (exact) GalaxyMapRect
---@field x number
---@field y number
---@field w number
---@field h number

---@class (exact) GalaxyMapButton: GalaxyMapRect
---@field id integer the system it acts on
---@field route integer[]|nil (SET DESTINATION) the route to it

---@class (exact) GalaxyMapPill: GalaxyMapRect
---@field id string the filter's id

---@class (exact) GalaxyMapFleetPill: GalaxyMapRect
---@field fleetId integer

---@class (exact) GalaxyMapMenuItem: GalaxyMapRect
---@field enabled boolean
---@field action fun()

---The galaxy map's view (GalaxyMap:create).
---@class (exact) GalaxyMapState
---@field enabled boolean
---@field galaxy Galaxy|nil
---@field currentId integer the system the ship is in
---@field visited table<integer, boolean>
---@field selectedId integer|nil
---@field hoveredId integer|nil
---@field route integer[]|nil route to the selection (systems after the current one)
---@field course integer[]|nil the route the ship is following
---@field previewRouteGalaxy Galaxy|nil galaxy for which previewRoute was computed
---@field previewRouteFrom integer|nil origin system id for previewRoute
---@field previewRouteTo integer|nil target system id for previewRoute
---@field previewRoute integer[]|nil cached preview route for (previewRouteGalaxy, previewRouteFrom, previewRouteTo)
---@field contextMenu {systemId: integer, x: number, y: number}|nil
---@field menuItems GalaxyMapMenuItem[]|nil hit rects from drawContextMenu
---@field destBtnRect GalaxyMapButton|nil SET DESTINATION on the info card
---@field claimBtnRect GalaxyMapButton|nil CLAIM SYSTEM on the info card
---@field filter string the active filter pill's id
---@field filterActive boolean whether a search query or non-"all" filter is active
---@field filterMatchCount integer number of systems matching current search/filter
---@field filterTotalSystems integer total number of systems in galaxy
---@field searchRect GalaxyMapRect|nil where the search box goes (legacy)
---@field filterRects GalaxyMapPill[]|nil
---@field fleetRects GalaxyMapFleetPill[]|nil
---@field overlayRects GalaxyMapRect[]|nil screen-space HmGui overlay bounds recorded each frame
---@field legendRect GalaxyMapRect|nil screen-space legend bounds recorded each frame
---@field centerX number
---@field centerZ number
---@field panX number
---@field panY number
---@field zoom number
---@field zoomTarget number
---@field zoomSpeed number
---@field minZoom number
---@field maxZoom number
---@field dragging boolean
---@field rDownX number|nil where the right button went down
---@field rDownY number|nil
---@field rDragged boolean
---@field lastMouseX number
---@field lastMouseY number

---@class (exact) GalaxyMap
---@field SEARCH_ID string
---@field FILTER_PILLS { id: string, label: string }[]
local GalaxyMap = {}

local PICK_RADIUS = 18 -- pixels

local COLORS = {
    background = Color(0.016, 0.024, 0.04, 1.0),
    grid       = Color(0.25, 0.72, 0.82, 0.055),
    link       = Color(1.0, 1.0, 1.0, 0.14),
    routeLink  = Color(0.25, 0.82, 0.75, 0.9),
    jumpReach  = Color(0.25, 0.85, 0.78, 0.38),
    system     = { 0.85, 0.88, 0.95 },
    visited    = { 0.45, 0.75, 1.0 },
    current    = { 0.3, 1.0, 0.4 },
    route      = { 1.0, 0.8, 0.3 },
    selected   = Color(1.0, 0.3, 0.3, 1.0),
    hovered    = Color(0.25, 0.82, 0.75, 0.92),
}

local SHARE_ARC_SEGS = 40
---@type number[]
local SHARE_ARC_COS1 = {}
---@type number[]
local SHARE_ARC_SIN1 = {}
---@type number[]
local SHARE_ARC_COS2 = {}
---@type number[]
local SHARE_ARC_SIN2 = {}
do
    local a0 = -math.pi / 2
    local twoPi = 2 * math.pi
    for k = 0, SHARE_ARC_SEGS - 1 do
        local idx = k + 1
        local t1 = a0 + k / SHARE_ARC_SEGS * twoPi
        local t2 = a0 + (k + 0.8) / SHARE_ARC_SEGS * twoPi
        SHARE_ARC_COS1[idx] = math.cos(t1)
        SHARE_ARC_SIN1[idx] = math.sin(t1)
        SHARE_ARC_COS2[idx] = math.cos(t2)
        SHARE_ARC_SIN2[idx] = math.sin(t2)
    end
end

---@type table<integer, boolean>
local scratchOnRoute = {}
---@type table<integer, boolean>
local scratchRouteLinks = {}
---@type table<integer, BountyContract>
local scratchBountyIn = {}
---@type table<integer, Contract>
local scratchContractIn = {}
---@type table<integer, boolean>
local scratchMatchedById = {}

---@return GalaxyMapState
function GalaxyMap:create()
    ---@type GalaxyMapState
    return {
        enabled       = false,
        galaxy        = nil,
        currentId     = 1,
        visited       = {},
        selectedId    = nil,
        hoveredId     = nil,
        route              = nil,
        course             = nil,
        previewRouteGalaxy = nil,
        previewRouteFrom   = nil,
        previewRouteTo     = nil,
        previewRoute       = nil,
        contextMenu        = nil,
        menuItems     = nil,
        destBtnRect   = nil,
        claimBtnRect  = nil,
        filter        = "all",
        filterActive  = false,
        filterMatchCount = 0,
        filterTotalSystems = 0,
        searchRect    = nil,
        filterRects   = nil,
        fleetRects    = nil,
        overlayRects  = nil,
        legendRect    = nil,
        centerX       = 0,
        centerZ       = 0,
        panX          = 0,
        panY          = 0,
        zoom          = 1,
        zoomTarget    = 1,
        zoomSpeed     = 0.15,
        minZoom       = 0.2,
        maxZoom       = 50,
        dragging      = false,
        rDownX        = nil,
        rDownY        = nil,
        rDragged      = false,
        lastMouseX    = 0,
        lastMouseY    = 0,
    }
end

---@param state GalaxyMapState
local function clearPreviewRouteCache(state)
    state.previewRouteGalaxy = nil
    state.previewRouteFrom = nil
    state.previewRouteTo = nil
    state.previewRoute = nil
end

---@param state GalaxyMapState
---@param galaxy Galaxy
---@param from integer
---@param to integer
---@return integer[]|nil
local function previewRoute(state, galaxy, from, to)
    if from == to then return nil end
    if state.previewRouteGalaxy == galaxy
        and state.previewRouteFrom == from
        and state.previewRouteTo == to
    then
        return state.previewRoute
    end
    local route = GalaxyGenerator:route(galaxy, from, to)
    state.previewRouteGalaxy = galaxy
    state.previewRouteFrom = from
    state.previewRouteTo = to
    state.previewRoute = route
    return route
end

---@param route integer[]|nil
---@return integer[]|nil
local function copyRoute(route)
    if not route then return nil end
    ---@type integer[]
    local copy = {}
    for i = 1, #route do
        copy[i] = route[i]
    end
    return copy
end

--- Dismiss any open context menu popup. Returns true if one was open.
---@param state GalaxyMapState|nil
---@return boolean
function GalaxyMap:dismissContextMenu(state)
    if not state then return false end
    local wasOpen = state.contextMenu ~= nil
    state.contextMenu = nil
    state.menuItems = nil
    return wasOpen
end

--- Show the galaxy, centred and fitted to the window.
---@param state GalaxyMapState
---@param galaxy Galaxy
---@param currentId integer the system the ship is in
---@param course integer[]|nil the route being followed, if any
function GalaxyMap:open(state, galaxy, currentId, course)
    state.galaxy = galaxy
    state.currentId = currentId
    state.visited[currentId] = true
    state.course = course
    state.selectedId = nil
    state.hoveredId = nil
    state.route = nil
    clearPreviewRouteCache(state)
    state.contextMenu = nil
    state.menuItems = nil
    state.destBtnRect = nil
    state.claimBtnRect = nil
    state.overlayRects = nil
    state.legendRect = nil
    state.rDownX, state.rDownY, state.rDragged = nil, nil, false
    if Meridian then SystemSurveyLog:recordSystemVisit(Meridian) end

    ---@type number, number, number, number
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for _, system in ipairs(galaxy.systems) do
        local p = system.position
        if p.x < minX then minX = p.x end
        if p.x > maxX then maxX = p.x end
        if p.z < minZ then minZ = p.z end
        if p.z > maxZ then maxZ = p.z end
    end
    state.centerX, state.centerZ = (minX + maxX) / 2, (minZ + maxZ) / 2
    state.panX, state.panY = 0, 0
    ---@type number
    local span = math.max(maxX - minX, maxZ - minZ, 1)
    state.zoom = math.min(Window:width(), Window:height()) * 0.8 / span
    state.zoomTarget = state.zoom
    state.minZoom = state.zoom * 0.2
    state.maxZoom = state.zoom * 50
end

--- Forget the systems visited (a new game).
---@param state GalaxyMapState
function GalaxyMap:reset(state)
    state.visited = {}
    state.course = nil
    state.contextMenu = nil
    state.overlayRects = nil
    state.legendRect = nil
    clearPreviewRouteCache(state)
    TextEntry.clearSearch(SEARCH_ID)
    state.filter = "all"
end

---@param state GalaxyMapState
---@param system GalaxySystem
---@return number x, number y screen position
---@param cx number the map's centre on screen
---@param cy number
local function toScreen(state, system, cx, cy)
    local p = system.position
    return cx + (p.x - state.centerX + state.panX) * state.zoom,
           cy + (p.z - state.centerZ + state.panY) * state.zoom
end

--- A system's hostility level (Config.game.hostility.levels), or nil.
---@param system GalaxySystem
---@return { name?: string, color?: number[], [string]: unknown }|nil
local function hostilityOf(system)
    return system.hostility and Config.game.hostility.levels[system.hostility] or nil
end

---@param state GalaxyMapState
---@param mx number
---@param my number
---@return GalaxySystem|nil
local function pickSystem(state, mx, my)
    local cx, cy = Window:width() / 2, Window:height() / 2
    local best, bestDist = nil, PICK_RADIUS
    for _, system in ipairs(state.galaxy.systems) do
        local sx, sy = toScreen(state, system, cx, cy)
        local d = math.sqrt((sx - mx) ^ 2 + (sy - my) ^ 2)
        if d < bestDist then best, bestDist = system, d end
    end
    return best
end

---@param mx number
---@param my number
---@param r GalaxyMapRect|nil
---@return boolean
local function inRect(mx, my, r)
    return r ~= nil and mx >= r.x and mx <= r.x + r.w and my >= r.y and my <= r.y + r.h
end

---@param state GalaxyMapState
---@param mx number
---@param my number
---@return boolean
local function isOverOverlay(state, mx, my)
    local rects = state.overlayRects
    if not rects then return false end
    for i = 1, #rects do
        if inRect(mx, my, rects[i]) then return true end
    end
    return false
end

---@param state GalaxyMapState
---@param route integer[]|nil
local function setDestination(state, route)
    if not route or #route == 0 then return end
    local game = Meridian
    if not game then return end
    local course = copyRoute(route)
    if not course then return end
    Sfx.play("ui_confirm", 0.75)
    game:setCourse(course)
    state.course = course
    if game.closeMap then
        game:closeMap()
    else
        state.contextMenu = nil
        state.enabled = false
    end
end

local FILTER_PILLS = {
    { id = "all",       label = "ALL" },
    { id = "visited",   label = "VISITED" },
    { id = "resources", label = "RESOURCES" },
    { id = "stations",  label = "STATIONS" },
    { id = "safe",      label = "SAFE" },
    { id = "lawless",   label = "LAWLESS" },
    { id = "influence", label = "INFLUENCE" },
}

GalaxyMap.SEARCH_ID = SEARCH_ID
GalaxyMap.FILTER_PILLS = FILTER_PILLS

--- Set the ship's course to `route` and close the galaxy map.
---@param state GalaxyMapState
---@param route integer[]|nil
function GalaxyMap:setDestination(state, route)
    setDestination(state, route)
end

--- Request confirmation and claim `id` for the player's faction.
---@param state GalaxyMapState
---@param id integer
function GalaxyMap:claimSystem(state, id)
    if not state.galaxy or not state.galaxy.systems[id] then return end
    local PlayerFaction = require("Modules.NPC.PlayerFaction")
    local name = state.galaxy.systems[id].name
    -- Asked first when it would turn the owner hostile (the map closes
    -- for the question)
    Meridian:confirmStandingCost("Claiming " .. name, PlayerFaction:claimStanding(id), function()
        local ok, err = PlayerFaction:claim(id)
        Sfx.play(ok and "ui_confirm" or "ui_error", 0.75)
        if ok then require("Shared.Audio.ShipVoice").play("system_claimed") end
        Meridian:notify(ok and (name .. " joins " .. PlayerFaction.name .. "!")
            or ("Cannot claim: " .. tostring(err)), ok and PlayerFaction:color() or { 1.0, 0.4, 0.3 })
    end)
end

--- Whether the player may claim a system now (their share leads there).
---@param id integer
---@return boolean
local function claimable(id)
    local PlayerFaction = require("Modules.NPC.PlayerFaction")
    return PlayerFaction.founded and (PlayerFaction:canClaim(id)) or false
end

---@param id integer
---@return boolean
function GalaxyMap:isClaimable(id)
    return claimable(id)
end

---@param system GalaxySystem
---@return { name?: string, color?: number[], [string]: unknown }|nil
function GalaxyMap:hostilityOf(system)
    return system.hostility and Config.game.hostility.levels[system.hostility] or nil
end

--- Resolve the system currently shown in the info panel (hovered, selected, or
--- course destination) and its cached route.
---@param state GalaxyMapState
---@return integer|nil id
---@return GalaxySystem|nil system
---@return boolean previewing
---@return integer[]|nil route
function GalaxyMap:resolveInfoTarget(state)
    local galaxy = state.galaxy
    if not galaxy then return nil, nil, false, nil end
    local previewing = state.hoveredId ~= nil and state.hoveredId ~= state.selectedId
    local id = state.hoveredId or state.selectedId or (state.course and state.course[#state.course])
    if not id then return nil, nil, false, nil end
    local system = galaxy.systems[id]
    if not system then return nil, nil, false, nil end
    ---@type integer[]|nil
    local route
    if previewing then
        route = previewRoute(state, galaxy, state.currentId, id)
    elseif state.selectedId then
        route = state.route
    else
        route = state.course
    end
    return id, system, previewing, route
end

--- A system's shares as a ring of arcs round it, each in its holder's
--- colour (the player's brightest).
---@param px number
---@param py number
---@param rad number
---@param systemId integer
---@param alpha number
local function shareArcs(px, py, rad, systemId, alpha)
    ---@type integer
    local done = 0
    local list = Polities:sharesOf(systemId)
    for i, sh in ipairs(list) do
        ---@type integer
        local n = i == #list and (SHARE_ARC_SEGS - done) or math.floor(sh.share * SHARE_ARC_SEGS + 0.5)
        if n > 0 then
            local _, c = Polities:holderName(sh.id)
            local a = (sh.id == Polities.PLAYER and 0.95 or 0.55) * alpha
            local col = Color(c[1], c[2], c[3], a)
            local last = math.min(SHARE_ARC_SEGS - 1, done + n - 1)
            for k = done, last do
                local idx = k + 1
                DrawEx.Line(
                    px + SHARE_ARC_COS1[idx] * rad, py + SHARE_ARC_SIN1[idx] * rad,
                    px + SHARE_ARC_COS2[idx] * rad, py + SHARE_ARC_SIN2[idx] * rad,
                    col
                )
            end
            done = done + n
        end
    end
end

---@param state GalaxyMapState
---@param system GalaxySystem
---@param query string
---@return boolean
local function systemMatchesFilter(state, system, query)
    local id = system.id
    local f = state.filter or "all"
    if f == "visited" then
        local survey = SystemSurveyLog:get(id)
        if not (state.visited[id] or (survey and survey.visited) or id == state.currentId) then
            return false
        end
    elseif f == "resources" then
        if #SystemSurveyLog:resourcesIn(id) == 0 then return false end
    elseif f == "stations" then
        if #SystemSurveyLog:stationsIn(id) == 0 then return false end
    elseif f == "safe" then
        if system.hostility and system.hostility > 2 then return false end
    elseif f == "lawless" then
        if not system.hostility or system.hostility < 4 then return false end
    elseif f == "influence" then
        local appealed = false
        for _, appeal in ipairs(Relief.appeals) do
            if appeal.systemId == id then appealed = true end
        end
        if Polities:shareOf(id, Polities.PLAYER) < 0.005 and not claimable(id) and not appealed then return false end
    end

    if query ~= "" then
        if system.name and system.name:lower():find(query, 1, true) then
            return true
        end
        local resources = SystemSurveyLog:resourcesIn(id)
        for _, r in ipairs(resources) do
            if r.item and r.item.displayName and r.item.displayName:lower():find(query, 1, true) then
                return true
            end
            if r.kind and r.kind:lower():find(query, 1, true) then
                return true
            end
        end
        return false
    end

    return true
end

---@param state GalaxyMapState
---@param dt number
function GalaxyMap:updateInput(state, dt)
    if not state.enabled or not state.galaxy then return end

    local MapActions = require("Input.ActionBindings.MapActions")
    MapActions.Zoom:update(dt)
    MapActions.Pan:update(dt)
    MapActions.Drag:update(dt)
    MapActions.Select:update(dt)

    local mouse = Input:mouse()
    local mp = mouse:position()
    local overOverlay = isOverOverlay(state, mp.x, mp.y)

    local scrollY = MapActions.Zoom:get()
    if not overOverlay and math.abs(scrollY) > 0.001 then
        state.zoomTarget = Math.Clamp(state.zoomTarget * math.exp(state.zoomSpeed * scrollY),
            state.minZoom, state.maxZoom)
    end
    local logCurrent, logTarget = math.log(state.zoom), math.log(state.zoomTarget)
    if math.abs(logTarget - logCurrent) > 0.0001 then
        state.zoom = math.exp(logCurrent + (logTarget - logCurrent) * math.min(1, 12 * dt))
    else
        state.zoom = state.zoomTarget
    end

    -- Track right-click vs right-drag pan
    if mouse:isPressed(MouseControl.Right) and not overOverlay then
        state.rDownX, state.rDownY, state.rDragged = mp.x, mp.y, false
    end
    if (MapActions.Pan:isDown() or MapActions.Drag:isDown()) and (state.dragging or not overOverlay) then
        if state.rDownX and ((mp.x - state.rDownX) ^ 2 + (mp.y - state.rDownY) ^ 2) > 36 then
            state.rDragged = true
            state.contextMenu = nil
        end
        if state.dragging then
            state.panX = state.panX + (mp.x - state.lastMouseX) / state.zoom
            state.panY = state.panY + (mp.y - state.lastMouseY) / state.zoom
        end
        state.dragging = true
    else
        state.dragging = false
    end
    state.lastMouseX, state.lastMouseY = mp.x, mp.y

    -- Quick right-click (not a pan drag): open system context menu
    if mouse:isReleased(MouseControl.Right) then
        if not state.rDragged and not overOverlay then
            local best = pickSystem(state, mp.x, mp.y)
            if best then
                Sfx.play("ui_click", 0.65)
                state.selectedId = best.id
                state.route = GalaxyGenerator:route(state.galaxy, state.currentId, best.id)
                state.contextMenu = { systemId = best.id, x = mp.x, y = mp.y }
            else
                state.contextMenu = nil
            end
        end
        state.rDownX, state.rDownY, state.rDragged = nil, nil, false
    end

    -- Hover preview (suppressed while dragging, over an open context menu, or over an HmGui overlay)
    if state.contextMenu or state.dragging or overOverlay then
        state.hoveredId = nil
    else
        local hov = pickSystem(state, mp.x, mp.y)
        state.hoveredId = hov and hov.id or nil
    end

    -- Left-click: handle context menu, HmGui overlays, fleet strip, then system pick
    if MapActions.Select:isPressed() then
        if state.contextMenu and state.menuItems then
            for _, mi in ipairs(state.menuItems) do
                if mi.enabled and inRect(mp.x, mp.y, mi) then
                    mi.action()
                    return
                end
            end
            state.contextMenu = nil
            return
        end
        if overOverlay then return end
        if state.fleetRects then
            local PlayerArmy = require("Modules.NPC.PlayerArmy")
            for _, fr in ipairs(state.fleetRects) do
                if inRect(mp.x, mp.y, fr) then
                    Sfx.play("ui_click", 0.65)
                    PlayerArmy.selectedFleetId = fr.fleetId
                    return
                end
            end
        end
        local best = pickSystem(state, mp.x, mp.y)
        state.selectedId = best and best.id or nil
        state.route = best and GalaxyGenerator:route(state.galaxy, state.currentId, best.id) or nil
        if best then Sfx.play("ui_click", 0.6) end
    end
end

--- The route the map shows: the one to the selection, else the course.
---@param state GalaxyMapState
---@return integer[]|nil
local function shownRoute(state)
    if state.selectedId then return state.route end
    return state.course
end

---@type { nx: number, ny: number, a: number, sz: number, col: Color }[]|nil
local BG_STARS = nil
---@return { nx: number, ny: number, a: number, sz: number, col: Color }[]
local function ensureBgStars()
    if BG_STARS then return BG_STARS end
    BG_STARS = {}
    ---@type integer
    local v = 13371
    for i = 1, 95 do
        ---@type integer
        local v1 = (v * 1103515245 + 12345) % 2147483648
        local nx = (v1 % 10000) / 10000
        ---@type integer
        local v2 = (v1 * 1103515245 + 12345) % 2147483648
        local ny = (v2 % 10000) / 10000
        ---@type integer
        local v3 = (v2 * 1103515245 + 12345) % 2147483648
        local a = 0.08 + ((v3 % 22) / 100)
        v = v3
        BG_STARS[i] = { nx = nx, ny = ny, a = a, sz = (i % 5 == 0) and 2.0 or 1.2, col = Color(0.75, 0.88, 1.0, a) }
    end
    return BG_STARS
end

---@param state GalaxyMapState
---@param x number
---@param y number
---@param sx number
---@param sy number
function GalaxyMap:draw(state, x, y, sx, sy)
    local galaxy = state.galaxy
    if not state.enabled or not galaxy then return end
    local cx, cy = x + sx / 2, y + sy / 2

    DrawEx.SimpleRect(x, y, sx, sy, COLORS.background)

    -- Faint background starfield
    local s = EdgeStyle.hudScale()
    local topH = MapFrame.topBarHeight(s)
    local bottomH = MapFrame.bottomBarHeight(s)
    local topY = y + topH
    for _, st in ipairs(ensureBgStars()) do
        local bx = x + st.nx * sx
        local by = topY + st.ny * (sy - topH)
        DrawEx.SimpleRect(bx, by, st.sz, st.sz, st.col)
    end

    -- Subtle holographic blueprint sector grid + edge coordinates (A..L / 01..08)
    local gridStep = 120
    local gridCol = COLORS.grid
    local gridFontSize = EdgeStyle.screenFontSize(EdgeStyle.type.mono, s)
    local gridLabelW = math.max(24, gridFontSize * 2)
    local gridLabelH = math.max(14, gridFontSize + 2)
    local colIdx = 1
    for gx = x + gridStep, x + sx - 40, gridStep do
        DrawEx.SimpleLine(gx, topY, gx, y + sy, gridCol, 1)
        if colIdx <= 26 then
            DrawEx.TextAlpha('FiraMono', string.char(64 + colIdx), gridFontSize, gx + 5, topY + 4, gridLabelW, gridLabelH,
                0.35, 0.72, 0.82, 0.28, 0, 0.5)
        end
        colIdx = colIdx + 1
    end
    local rowIdx = 1
    for gy = topY + 100, y + sy - 40, 100 do
        DrawEx.SimpleLine(x, gy, x + sx, gy, gridCol, 1)
        DrawEx.TextAlpha('FiraMono', string.format("%02d", rowIdx), gridFontSize, x + 8, gy - gridLabelH, gridLabelW, gridLabelH,
            0.35, 0.72, 0.82, 0.28, 0, 0.5)
        rowIdx = rowIdx + 1
    end

    -- Which systems and links are on the shown route
    local route = shownRoute(state)
    local onRoute, routeLinks = scratchOnRoute, scratchRouteLinks
    for k in pairs(onRoute) do onRoute[k] = nil end
    for k in pairs(routeLinks) do routeLinks[k] = nil end
    if route then
        local from = state.currentId
        for _, id in ipairs(route) do
            onRoute[id] = true
            local link = GalaxyGenerator:linkBetween(galaxy, from, id)
            if link then routeLinks[link.id] = true end
            from = id
        end
    end

    -- Territories: soft disc + crisp outer sovereignty ring in the owner's colour
    for _, system in ipairs(galaxy.systems) do
        local owner = Polities:ownerOf(system.id)
        if owner then
            local px, py = toScreen(state, system, cx, cy)
            local c = owner.color
            local ctrl = Polities:controlOf(system.id)
            local rad = (owner.capital == system.id) and 34 or 28
            DrawEx.Circle(px, py, rad, Color(c[1], c[2], c[3], 0.07 + 0.11 * ctrl))
            shareArcs(px, py, rad, system.id, 1)
            if claimable(system.id) then
                local pulse = 0.55 + 0.45 * math.sin((Meridian and Meridian.simTime or 0) * 3)
                DrawEx.Ring(px, py, rad + 5, Color(1.0, 0.82, 0.22, 0.5 + 0.4 * pulse), true)
            end
        end
    end

    -- Relief appeals: a diamond in the crisis's colour above the system
    for _, appeal in ipairs(Relief.appeals) do
        local system = galaxy.systems[appeal.systemId]
        if system then
            local px, py = toScreen(state, system, cx, cy)
            local k = Relief.KIND_COLORS[appeal.kind]
            local col = Color(k[1], k[2], k[3], 0.95)
            local dx, dy = px + 26, py - 26
            local r = 6
            DrawEx.Line(dx, dy - r, dx + r, dy, col)
            DrawEx.Line(dx + r, dy, dx, dy + r, col)
            DrawEx.Line(dx, dy + r, dx - r, dy, col)
            DrawEx.Line(dx - r, dy, dx, dy - r, col)
            DrawEx.Line(dx, dy - 3, dx, dy + 1, col)
        end
    end

    -- Links; inside one territory in its colour
    for _, link in ipairs(galaxy.links) do
        local ax, ay = toScreen(state, galaxy.systems[link.a], cx, cy)
        local bx, by = toScreen(state, galaxy.systems[link.b], cx, cy)
        local color = routeLinks[link.id] and COLORS.routeLink or COLORS.link
        local ownerA, ownerB = Polities:ownerOf(link.a), Polities:ownerOf(link.b)
        if not routeLinks[link.id] and ownerA and ownerA == ownerB then
            color = Color.from(ownerA.color, 0.55)
        end
        DrawEx.Line(ax, ay, bx, by, color)
    end

    -- The jump drive's reach, round where you are (a capital with a drive)
    local game = Meridian
    local reach = game and game.jumpDriveReach and game:jumpDriveReach() or 0
    if reach > 0 and galaxy.radius and galaxy.systems[state.currentId] then
        local hx, hy = toScreen(state, galaxy.systems[state.currentId], cx, cy)
        local r = reach * galaxy.radius * state.zoom
        if r > 4 and r < math.max(sx, sy) * 4 then
            DrawEx.Ring(hx, hy, r, COLORS.jumpReach, false)
        end
    end

    -- Where the bounty contracts' targets are (the hardest one per system)
    local bountyIn = scratchBountyIn
    for k in pairs(bountyIn) do bountyIn[k] = nil end
    for _, k in ipairs(BountyBoard.contracts) do
        local sid = k.systemId
        if sid and not k.revenge and (not bountyIn[sid] or k.tier > bountyIn[sid].tier) then
            bountyIn[sid] = k
        end
    end

    -- Where station contracts are to be handed in (the first per system)
    local contractIn = scratchContractIn
    for k in pairs(contractIn) do contractIn[k] = nil end
    for _, k in ipairs(ContractBoard.contracts) do
        local _, _, system = ContractBoard.handInAt(k)
        if system and not contractIn[system] then contractIn[system] = k end
    end

    -- Active search / filter matching
    local query = TextEntry.query(SEARCH_ID)
    local filterActive = (query ~= "") or ((state.filter or "all") ~= "all")
    local matchedById = scratchMatchedById
    for k in pairs(matchedById) do matchedById[k] = nil end
    local matchCount = 0
    if filterActive then
        for _, system in ipairs(galaxy.systems) do
            if systemMatchesFilter(state, system, query) then
                matchedById[system.id] = true
                matchCount = matchCount + 1
            end
        end
    end
    state.filterActive = filterActive
    state.filterMatchCount = matchCount
    state.filterTotalSystems = #galaxy.systems

    -- Systems; geometric markers: diamond for capitals, square for visited, hollow ring for uncharted
    local labels = MapLabels.begin()
    ---@type number|nil, number|nil
    local hereX, hereY
    for _, system in ipairs(galaxy.systems) do
        local px, py = toScreen(state, system, cx, cy)
        if px > x - 50 and px < x + sx + 50 and py > y - 50 and py < y + sy + 50 then
            local isMatch = not filterActive or matchedById[system.id] == true
            local alpha = isMatch and 1.0 or 0.22
            local level = hostilityOf(system)
            local c = level and level.color or COLORS.system
            local owner = Polities:ownerOf(system.id)
            local isCapital = owner ~= nil and owner.capital == system.id
            local isVisited = state.visited[system.id] == true or system.id == state.currentId
            local size = isVisited and 8 or 6
            if system.id == state.currentId then size = 10 end

            if isCapital then
                local r = size * 0.85
                DrawEx.PointGlow(px, py, r * 2.2, Color(c[1], c[2], c[3], 0.35 * alpha))
                DrawEx.SimpleTri(px, py - r, px + r, py, px, py + r, Color(c[1], c[2], c[3], alpha))
                DrawEx.SimpleTri(px, py - r, px - r, py, px, py + r, Color(c[1], c[2], c[3], alpha))
                DrawEx.SimpleRect(px - 2, py - 2, 4, 4, Color(1, 1, 1, 0.9 * alpha))
            elseif isVisited then
                DrawEx.PointGlow(px, py, size * 1.6, Color(c[1], c[2], c[3], 0.25 * alpha))
                DrawEx.Rect(px - size / 2, py - size / 2, size, size, Color(c[1], c[2], c[3], alpha))
                DrawEx.SimpleBorder(1, px - size / 2, py - size / 2, size, size, Color(0.92, 0.96, 1.0, 0.55 * alpha))
            else
                DrawEx.Circle(px, py, size * 0.65, Color(0.02, 0.04, 0.08, alpha))
                DrawEx.Ring(px, py, size * 0.72, Color(c[1], c[2], c[3], 0.9 * alpha), false)
            end
            if filterActive and isMatch then
                DrawEx.Ring(px, py, size + 6, Color(1.0, 0.85, 0.30, 0.95), true)
            end
            if system.id == state.currentId then
                hereX, hereY = px, py
            elseif onRoute[system.id] then
                DrawEx.Ring(px, py, size + 4, Color(1.0, 0.8, 0.3, 0.9), false)
            end
            if system.id == state.selectedId then
                DrawEx.Ring(px, py, size + 9, COLORS.selected, true)
            elseif system.id == state.hoveredId then
                DrawEx.Ring(px, py, size + 9, COLORS.hovered, true)
            end
            -- A bounty contract's target is here: a ring in its difficulty's colour
            local hunted = bountyIn[system.id]
            if hunted then
                local tc = BountyBoard.tierColor(hunted.tier)
                DrawEx.Ring(px, py, size + 14, Color(tc[1], tc[2], tc[3], 0.9 * alpha), false)
            end
            -- A station contract is handed in here: a ring in its kind's colour
            local job = contractIn[system.id]
            if job then
                local kc = ContractBoard.kindColor(job.kind)
                DrawEx.Ring(px, py, size + 19, Color(kc[1], kc[2], kc[3], 0.8 * alpha), false)
            end
            -- Home station system indicator: crisp teal house icon above the system node
            local homeSysId = game and game.homeStation and game.homeStation.systemId or nil
            local isHomeSys = homeSysId ~= nil and system.id == homeSysId
            if isHomeSys then
                local hc = Color(0.32, 0.92, 0.85, 0.95 * alpha)
                DrawEx.Ring(px, py, size + 6, Color(0.32, 0.92, 0.85, 0.85 * alpha), false)
                local hx, hy = px, py - size - 11
                DrawEx.SimpleLine(hx - 6, hy + 1, hx, hy - 5, hc, 1.8)
                DrawEx.SimpleLine(hx, hy - 5, hx + 6, hy + 1, hc, 1.8)
                DrawEx.SimpleLine(hx - 4, hy + 0.5, hx - 4, hy + 6, hc, 1.5)
                DrawEx.SimpleLine(hx + 4, hy + 0.5, hx + 4, hy + 6, hc, 1.5)
                DrawEx.SimpleLine(hx - 4, hy + 6, hx + 4, hy + 6, hc, 1.5)
            end
            local label = isHomeSys and (system.name .. " [HOME]") or system.name
            MapLabels.add(labels, {
                text = label, x = px, y = py, anchor = size / 2 + 2, size = EdgeStyle.MIN_DESIGN_PX,
                -- The selection, hover, home system, and where you are always; then matches & route
                always = system.id == state.selectedId or system.id == state.hoveredId
                    or system.id == state.currentId or isHomeSys,
                priority = isHomeSys and 80 or ((filterActive and isMatch) and 40
                    or (onRoute[system.id] and 50 or (state.visited[system.id] and 20 or 10))),
                color = isHomeSys and { 0.32, 0.92, 0.85, 0.98 * alpha } or { c[1], c[2], c[3], 0.95 * alpha },
            })
        end
    end
    -- Live 4X/RTS PlayerArmy fleets (moving along jump lanes or stationed)
    local PlayerArmy = require("Modules.NPC.PlayerArmy")
    for _, fleet in ipairs(PlayerArmy.fleets) do
        if #fleet.ships > 0 then
            local fromSys = galaxy.systems[fleet.systemId]
            if fromSys then
                local isHostileOrder = (fleet.order == "invade" or fleet.order == "raid")
                local fc = isHostileOrder and { 1.00, 0.48, 0.25 } or { 0.30, 0.92, 0.98 }
                local fx, fy = toScreen(state, fromSys, cx, cy)
                if fleet.route and #fleet.route > 0 then
                    -- Draw full fleet transit route
                    local prevX, prevY = fx, fy
                    for _, rid in ipairs(fleet.route) do
                        local rsys = galaxy.systems[rid]
                        if rsys then
                            local nx, ny = toScreen(state, rsys, cx, cy)
                            DrawEx.Line(prevX, prevY, nx, ny, Color(fc[1], fc[2], fc[3], 0.72))
                            prevX, prevY = nx, ny
                        end
                    end
                    -- Interpolate fleet icon along current jump leg
                    local nextSys = galaxy.systems[fleet.route[1]]
                    if nextSys then
                        local nx, ny = toScreen(state, nextSys, cx, cy)
                        local t = Math.Clamp(fleet.legProgress or 0, 0, 1)
                        fx = fx + (nx - fx) * t
                        fy = fy + (ny - fy) * t
                    end
                else
                    fx, fy = fx + 12, fy - 12
                end
                DrawEx.Circle(fx, fy, 5, Color(fc[1], fc[2], fc[3], 1.0))
                DrawEx.Ring(fx, fy, 9, Color(fc[1], fc[2], fc[3], 0.85), true)
                local tag = fleet.name .. " (" .. Copy.fleetOrderLabel(fleet.order) .. ")"
                MapLabels.add(labels, {
                    text = tag, x = fx, y = fy, anchor = 10, size = EdgeStyle.MIN_DESIGN_PX,
                    always = true, priority = 60,
                    color = { fc[1], fc[2], fc[3], 1.0 },
                })
            end
        end
    end

    -- Where you are: the same cross as the system map, over everything
    local labelH = math.max(1, sy - topH - bottomH)
    if hereX and hereY then
        MapLabels.playerMarker(labels, hereX, hereY, x, y + topH, sx, labelH)
    end
    -- Keep labels clear of HmGui overlays, legend, fleet strip, and bottom controls
    if state.overlayRects then
        for i = 1, #state.overlayRects do
            local r = state.overlayRects[i]
            MapLabels.reserve(labels, r.x, r.y, r.w, r.h)
        end
    end
    local legendRect = state.legendRect
    if legendRect then
        MapLabels.reserve(labels, legendRect.x, legendRect.y, legendRect.w, legendRect.h)
    end
    if state.fleetRects then
        for i = 1, #state.fleetRects do
            local r = state.fleetRects[i]
            MapLabels.reserve(labels, r.x, r.y, r.w, r.h)
        end
    end
    MapLabels.reserve(labels, x, y + sy - bottomH, sx, bottomH)
    MapLabels.draw(labels, x, y + topH, sx, labelH)

    self:drawLegend(x + 28, y + topH + 24, state)
    self:drawFleetTelemetry(state, x, y + topH + 16, sx)
    -- Search/filter bar and system info card are rendered in HmGui (MapOverlays)
    self:drawContextMenu(state)
end

local TEXT = { 0.89, 0.91, 0.93 }
local SUB = { 0.76, 0.79, 0.82 }
local DIM = { 0.55, 0.58, 0.62 }
local TEAL = { 0.25, 0.82, 0.75 }

---@param font string
---@param s string
---@param size number
---@param x number
---@param y number
---@param w number
---@param h number
---@param rgb number[]
---@param alignX number|nil
local function text(font, s, size, x, y, w, h, rgb, alignX)
    DrawEx.TextAlpha(font, s, EdgeStyle.screenFontSize(size), x, y, w, h, rgb[1], rgb[2], rgb[3], 1, alignX or 0, 0.5)
end

---@param px number
---@param py number
---@param pw number
---@param ph number
local function drawGlassPanel(px, py, pw, ph)
    DrawEx.SimpleRect(px, py, pw, ph, Color(0.022, 0.038, 0.068, 0.88))
    DrawEx.SimpleBorder(1, px, py, pw, ph, Color(0.38, 0.56, 0.74, 0.34))
    DrawEx.SimpleRect(px, py, pw, 2, Color(0.25, 0.82, 0.75, 0.82))
end

--- Top-center live fleet telemetry strip: shows active PlayerArmy fleets, orders,
--- and transit ETA; click a pill to select that fleet for right-click RTS dispatch.
---@param state GalaxyMapState
---@param x number
---@param y number
---@param sx number
function GalaxyMap:drawFleetTelemetry(state, x, y, sx)
    state.fleetRects = nil
    local PlayerArmy = require("Modules.NPC.PlayerArmy")
    ---@type ArmyFleet[]
    local active = {}
    for _, f in ipairs(PlayerArmy.fleets) do
        if #f.ships > 0 then active[#active + 1] = f end
    end
    if #active == 0 then return end

    local galaxy = state.galaxy
    local selected = PlayerArmy:selectedFleet()
    local mp = Input:mouse():position()
    local shown = math.min(3, #active)
    local pillW, pillH, gap = 236, 28, 10
    local totalW = shown * pillW + (shown - 1) * gap
    local startX = x + (sx - totalW) / 2
    ---@type GalaxyMapFleetPill[]
    local rects = {}

    for i = 1, shown do
        local f = active[i]
        local px = startX + (i - 1) * (pillW + gap)
        local r = { x = px, y = y, w = pillW, h = pillH, fleetId = f.id }
        local isSel = selected ~= nil and selected.id == f.id
        local isHov = inRect(mp.x, mp.y, r)
        local hostile = (f.order == "invade" or f.order == "raid")
        local ac = hostile and { 1.0, 0.48, 0.25 } or TEAL

        DrawEx.SimpleRect(r.x, r.y, r.w, r.h,
            isSel and Color(ac[1], ac[2], ac[3], 0.20)
            or (isHov and Color(ac[1], ac[2], ac[3], 0.12) or Color(0.022, 0.038, 0.068, 0.90)))
        DrawEx.SimpleBorder(1, r.x, r.y, r.w, r.h,
            isSel and Color(ac[1], ac[2], ac[3], 0.95) or Color(ac[1], ac[2], ac[3], 0.42))

        local destId = (f.route and #f.route > 0) and (f.targetSystemId or f.route[#f.route]) or f.systemId
        local sName = galaxy and galaxy.systems[destId] and galaxy.systems[destId].name or ("Sys " .. tostring(destId))
        local eta = ""
        if f.route and #f.route > 0 then
            local secs = math.max(1, math.floor((#f.route - (f.legProgress or 0)) * PlayerArmy.JUMP_TIME + 0.5))
            eta = string.format(" (%ds)", secs)
        end
        local rawLbl = string.format("%s · %s %s%s", f.name, f.order:upper(), sName, eta)
        local pillFont = Cache.Font('FiraMono', EdgeStyle.screenFontSize(EdgeStyle.type.mono))
        local lbl = EdgeStyle.truncate(rawLbl, pillFont, r.w - 16)
        text('FiraMono', lbl, EdgeStyle.type.mono, r.x + 8, r.y, r.w - 16, r.h, isSel and TEXT or ac, 0.5)
        rects[#rects + 1] = r
    end
    state.fleetRects = rects
end

--- What the colours mean, top left: who holds what, then the hostility key.
---@param x number
---@param y number
---@param state GalaxyMapState|nil
function GalaxyMap:drawLegend(x, y, state)
    ---@type Polity[]
    local powers = {}
    for _, p in ipairs(Polities.list) do
        if Polities:heldBy(p.id) > 0 then powers[#powers + 1] = p end
    end
    ---@type table<integer, { name: string, color: number[] }>
    local levels = Config.game.hostility.levels
    local first = 1
    if levels[0] and state and state.galaxy then
        for _, system in ipairs(state.galaxy.systems) do
            if system.hostility == 0 then first = 0 break end
        end
    end
    local hostCount = #levels - first + 1
    local panelW = 204
    local panelH = 22
        + (#powers > 0 and (20 + #powers * 22 + 12) or 0)
        + (20 + hostCount * 22)
    if state then state.legendRect = { x = x, y = y, w = panelW, h = panelH } end
    drawGlassPanel(x, y, panelW, panelH)

    local ix = x + 14
    local baseY = y + 12
    if #powers > 0 then
        text('RobotoMedium', "TERRITORY", 12, ix, baseY, panelW - 28, 14, TEAL)
        local rowStart = baseY + 20
        for i, p in ipairs(powers) do
            local rowY = rowStart + (i - 1) * 22
            local c = p.color
            DrawEx.Circle(ix + 4, rowY + 10, 4, Color(c[1], c[2], c[3], 1))
            text('Roboto', p.short, 12, ix + 15, rowY, 120, 20, SUB)
            text('FiraMono', tostring(Polities:heldBy(p.id)), 12, ix + 15, rowY, panelW - 44, 20, TEXT, 1)
        end
        baseY = rowStart + #powers * 22 + 10
        DrawEx.SimpleRect(ix, baseY - 5, panelW - 28, 1, Color(1, 1, 1, 0.08))
    end

    text('RobotoMedium', "HOSTILITY", 12, ix, baseY, panelW - 28, 14, DIM)
    local hostStart = baseY + 20
    for i = first, #levels do
        local rowY = hostStart + (i - first) * 22
        local level = levels[i]
        local c = level.color
        DrawEx.SimpleRect(ix, rowY + 6, 8, 8, Color(c[1], c[2], c[3], 1))
        text('Roboto', level.name, 12, ix + 15, rowY, 150, 20, SUB)
    end
end

--- Resource / system search bar and quick filter pills at bottom-left of the Galaxy Map.
---@param state GalaxyMapState
---@param x number
---@param y number
---@param filterActive boolean
---@param matchCount integer
---@param totalSystems integer
function GalaxyMap:drawSearchAndFilters(state, x, y, filterActive, matchCount, totalSystems)
    local mp = Input:mouse():position()
    local panelW, panelH = 446, 76
    drawGlassPanel(x, y - 10, panelW, panelH)
    x = x + 12

    -- The box itself is the UI's (drawSearchBox, over the map)
    local boxW, boxH = 246, 26
    state.searchRect = { x = x, y = y, w = boxW, h = boxH }

    if filterActive then
        local countTxt = string.format("%d / %d systems", matchCount, totalSystems)
        local countCol = matchCount > 0 and { 1.0, 0.85, 0.30 } or { 0.90, 0.42, 0.38 }
        text('FiraMono', countTxt, 12, x + boxW + 12, y, 160, boxH, countCol)
    end

    -- Filter pills row below the search box
    local py = y + boxH + 8
    local px = x
    local pillH = 22
    ---@type { x: number, y: number, w: number, h: number, id: string }[]
    local rects = {}
    local active = state.filter or "all"
    for _, pill in ipairs(FILTER_PILLS) do
        local pw = math.max(46, #pill.label * 7 + 18)
        local r = { x = px, y = py, w = pw, h = pillH, id = pill.id }
        local isSel = (active == pill.id)
        local isHov = inRect(mp.x, mp.y, r)
        DrawEx.SimpleRect(r.x, r.y, r.w, r.h,
            isSel and Color(0.25, 0.82, 0.75, 0.28)
            or (isHov and Color(0.25, 0.82, 0.75, 0.14) or Color(0.025, 0.045, 0.080, 0.86)))
        DrawEx.SimpleBorder(1, r.x, r.y, r.w, r.h,
            isSel and Color(0.25, 0.82, 0.75, 0.95)
            or (isHov and Color(0.45, 0.65, 0.82, 0.6) or Color(0.38, 0.56, 0.74, 0.32)))
        text('RobotoMedium', pill.label, 12, r.x, r.y, r.w, r.h, isSel and TEXT or SUB, 0.5)
        rects[#rects + 1] = r
        px = px + pw + 6
    end
    state.filterRects = rects
end

local SEARCH_BOX = Color(0.025, 0.045, 0.080, 0.92)
local SEARCH_EDGE = Color(0.38, 0.56, 0.74, 0.38)
local SEARCH_EDGE_ON = Color(0.25, 0.82, 0.75, 0.95)
local SEARCH_HINT = Color(0.52, 0.60, 0.68, 1.0)
local SEARCH_TEXT = Color(0.90, 0.94, 0.98, 1.0)
local SEARCH_SELECT = Color(0.25, 0.82, 0.75, 0.30)

--- The search box (TextEntry), over the map where drawSearchAndFilters
--- left room for it last frame. Drawn in the UI pass (InGame).
---@param state GalaxyMapState
function GalaxyMap:drawSearchBox(state)
    local r = state.enabled and state.searchRect
    if not r then return end
    Gui:beginLayerAtPos(Vec2f(r.x, r.y))
    TextEntry.search(SEARCH_ID, {
        width = r.w,
        height = r.h,
        hint = "Search resource or system...",
        font = Cache.Font("Roboto", 12),
        size = 12,
        pad = 10,
        colors = {
            box = SEARCH_BOX, edge = SEARCH_EDGE, edgeOn = SEARCH_EDGE_ON, hint = SEARCH_HINT,
            text = SEARCH_TEXT, select = SEARCH_SELECT, cross = SEARCH_HINT, crossOn = SEARCH_TEXT,
        },
        onTyped = Sfx.tick,
    })
    Gui:endLayer()
end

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

--- The highlighted, selected, or course-destination system card against the right edge.
---@param state GalaxyMapState
---@param right number the map's right edge
---@param y number
function GalaxyMap:drawInfo(state, right, y)
    state.destBtnRect = nil
    local id, system, previewing, route = self:resolveInfoTarget(state)
    if not id or not system then return end
    local galaxy = state.galaxy
    if not galaxy then return end

    local survey = SystemSurveyLog:get(id)
    local isVisited = state.visited[id] or (survey and survey.visited) or (id == state.currentId)
    local stations = SystemSurveyLog:stationsIn(id)
    local resources = SystemSurveyLog:resourcesIn(id)
    local obsFactions = SystemSurveyLog:factionsIn(id)
    local salvageSites = SystemSurveyLog:salvageSitesIn(id)

    -- Dynamic card height so stations, logged resources, and salvage sites fit cleanly
    local estH = 290
        + math.max(1, math.min(5, #stations)) * 20 + 30
        + math.max(1, math.min(8, #resources)) * 20 + 36
        + (#salvageSites > 0 and (math.min(4, #salvageSites) * 20 + 34) or 0)
        + (#obsFactions > 0 and 22 or 0)
        + ((route and id ~= state.currentId) and 48 or 0) + 32 + (claimable(id) and 40 or 0)
    local maxH = math.max(360, Window:height() - y - 24)
    local x, w = MapFrame.sidePanel(right, y - 24, math.min(maxH, estH))
    ---@type { y: number }
    local cursor = { y = y }

    local kicker = previewing and "SYSTEM" or (state.selectedId and "SELECTED" or "COURSE")
    text('RobotoMedium', kicker, 12, x, cursor.y, w, 14, TEAL)
    text('FiraMono', isVisited and "VISITED" or "UNCHARTED", 12, x, cursor.y, w, 14, isVisited and TEAL or DIM, 1)
    cursor.y = cursor.y + 20
    text('RobotoMedium', system.name, 24, x, cursor.y, w, 32, TEXT)
    cursor.y = cursor.y + 34

    local level = hostilityOf(system)
    if level then
        DrawEx.Circle(x + 4, cursor.y + 9, 4, Color.from(level.color, 1))
        text('Roboto', level.name, 13, x + 16, cursor.y, w, 18, SUB)
        cursor.y = cursor.y + 22
    end
    local held, heldColor = Polities:describe(id)
    if held then
        text('Roboto', held, 12, x, cursor.y, w, 18, heldColor or DIM)
        cursor.y = cursor.y + 20
    end
    -- The contest: a bar of the shares, and the top three
    do
        ---@type number, number
        local bx, used = x, 0
        local list = Polities:sharesOf(id)
        for i, sh in ipairs(list) do
            ---@type number
            local sw = i == #list and (w - used) or math.floor(w * sh.share + 0.5)
            local _, c = Polities:holderName(sh.id)
            if sw > 0 then DrawEx.SimpleRect(bx, cursor.y + 2, sw, 5, Color(c[1], c[2], c[3], sh.id == Polities.PLAYER and 1 or 0.7)) end
            bx, used = bx + sw, used + sw
        end
        cursor.y = cursor.y + 12
        text('Roboto', Polities:sharesLine(id, 3), 12, x, cursor.y, w, 18, SUB)
        cursor.y = cursor.y + 20
    end
    if #obsFactions > 0 then
        ---@type string[]
        local fnames = {}
        for _, fid in ipairs(obsFactions) do
            fnames[#fnames + 1] = Factions.name(fid)
        end
        text('Roboto', "Factions: " .. table.concat(fnames, ", "), 12, x, cursor.y, w, 18, SUB)
        cursor.y = cursor.y + 20
    end

    cursor.y = cursor.y + 4
    DrawEx.SimpleRect(x, cursor.y, w, 1, Color(1, 1, 1, 0.08))
    cursor.y = cursor.y + 10

    ---@param label string
    ---@param value string
    ---@param color? number[]
    local function row(label, value, color)
        text('Roboto', label, 12, x, cursor.y, w, 20, SUB)
        text('FiraMono', value, 12, x, cursor.y, w, 20, color or TEXT, 1)
        cursor.y = cursor.y + 22
    end
    ---@param s string
    ---@param color? number[]
    local function note(s, color)
        text('Roboto', s, 12, x, cursor.y, w, 18, color or DIM)
        cursor.y = cursor.y + 20
    end

    local here = galaxy.systems[state.currentId]
    if id == state.currentId then
        note("You are here", TEAL)
    elseif not route then
        note("No gate route")
    else
        local dx, dy, dz = system.position.x - here.position.x, system.position.y - here.position.y,
            system.position.z - here.position.z
        row("Distance", UniverseScaleConfig:formatDistance(math.sqrt(dx * dx + dy * dy + dz * dz)))
        row("Jumps", tostring(#route))
        local worst = nil
        for _, rid in ipairs(route) do
            local h = galaxy.systems[rid].hostility
            if h and (not worst or h > worst) then worst = h end
        end
        local worstLevel = worst and Config.game.hostility.levels[worst]
        if worstLevel and worstLevel.name and #route > 1 then row("Worst stop", worstLevel.name, worstLevel.color) end
    end
    row("Gate links", tostring(#system.links))

    -- The jump drive, for a capital that has one
    local game = Meridian
    local driveText, driveColor = nil, nil
    if game and game.jumpDriveLine then driveText, driveColor = game:jumpDriveLine(id) end
    if driveText then note(driveText, driveColor) end

    -- Stations section
    cursor.y = cursor.y + 6
    DrawEx.SimpleRect(x, cursor.y, w, 1, Color(1, 1, 1, 0.08))
    cursor.y = cursor.y + 10
    text('RobotoMedium', "STATIONS", 12, x, cursor.y, w, 14, DIM)
    cursor.y = cursor.y + 18
    if not isVisited and #stations == 0 then
        note("Uncharted — visit system to scan")
    elseif #stations == 0 then
        note("No stations recorded")
    else
        local shown = math.min(5, #stations)
        for i = 1, shown do
            local st = stations[i]
            local tag = st.archetype and ARCHETYPE_LABEL[st.archetype] or (st.hideout and "Hideout" or "Station")
            text('Roboto', st.name or "Station", 12, x, cursor.y, w - 76, 18, TEXT)
            text('FiraMono', tag, 12, x, cursor.y, w, 18, DIM, 1)
            cursor.y = cursor.y + 20
        end
        if #stations > shown then
            note(string.format("+%d more stations", #stations - shown))
        end
    end

    -- Logged Resources section
    cursor.y = cursor.y + 6
    DrawEx.SimpleRect(x, cursor.y, w, 1, Color(1, 1, 1, 0.08))
    cursor.y = cursor.y + 10
    text('RobotoMedium', "LOGGED RESOURCES", 12, x, cursor.y, w, 14, DIM)
    cursor.y = cursor.y + 18
    if #resources == 0 then
        note(isVisited and "No resources logged yet" or "Uncharted — harvest to log")
    else
        local shown = math.min(8, #resources)
        for i = 1, shown do
            local r = resources[i]
            local col = ItemTiers.colorOf(r.item)
            local rgb = col and { col.r, col.g, col.b } or TEXT
            local tag = KIND_LABEL[r.kind] or r.kind
            local rightTxt = r.count > 0 and string.format("%s · %d", tag, r.count) or tag
            text('RobotoMedium', r.item.displayName, 12, x, cursor.y, w - 80, 18, rgb)
            text('FiraMono', rightTxt, 12, x, cursor.y, w, 18, SUB, 1)
            cursor.y = cursor.y + 20
        end
        if #resources > shown then
            note(string.format("+%d more resources", #resources - shown))
        end
    end

    -- Discovered Salvage Sites section
    if #salvageSites > 0 then
        cursor.y = cursor.y + 6
        DrawEx.SimpleRect(x, cursor.y, w, 1, Color(1, 1, 1, 0.08))
        cursor.y = cursor.y + 10
        text('RobotoMedium', string.format("SALVAGE SITES (%d)", #salvageSites), 12, x, cursor.y, w, 14, DIM)
        cursor.y = cursor.y + 18
        local shown = math.min(4, #salvageSites)
        for i = 1, shown do
            local s = salvageSites[i]
            local rightTxt = s.cleared and "Cleared" or string.format("T%d", s.tier or 1)
            text('Roboto', s.name or "Salvage Site", 12, x, cursor.y, w - 64, 18, s.cleared and DIM or TEXT)
            text('FiraMono', rightTxt, 12, x, cursor.y, w, 18, s.cleared and DIM or TEAL, 1)
            cursor.y = cursor.y + 20
        end
        if #salvageSites > shown then
            note(string.format("+%d more salvage sites", #salvageSites - shown))
        end
    end

    -- Claim: the player's share leads here
    state.claimBtnRect = nil
    if claimable(id) then
        local PlayerFaction = require("Modules.NPC.PlayerFaction")
        cursor.y = cursor.y + 10
        local mp = Input:mouse():position()
        local btn = { x = x, y = cursor.y, w = w, h = 28, id = id }
        local hover = inRect(mp.x, mp.y, btn)
        DrawEx.SimpleRect(btn.x, btn.y, btn.w, btn.h, Color(1.0, 0.82, 0.22, hover and 0.34 or 0.2))
        DrawEx.SimpleBorder(1, btn.x, btn.y, btn.w, btn.h, Color(1.0, 0.82, 0.22, hover and 1.0 or 0.85))
        text('RobotoMedium', string.format("CLAIM SYSTEM  (%s)",
            require("Modules.Economy.Managers.PlayerWallet").format(PlayerFaction:claimCost(id))),
            12, btn.x, btn.y, btn.w, btn.h, TEXT, 0.5)
        state.claimBtnRect = btn
        cursor.y = cursor.y + 30
    end

    -- Clickable Set Destination button + hint
    if route and id ~= state.currentId then
        cursor.y = cursor.y + 10
        local mp = Input:mouse():position()
        local btn = { x = x, y = cursor.y, w = w, h = 28, route = route, id = id }
        local hover = inRect(mp.x, mp.y, btn)
        DrawEx.SimpleRect(btn.x, btn.y, btn.w, btn.h,
            Color(0.25, 0.82, 0.75, hover and 0.34 or 0.20))
        DrawEx.SimpleBorder(1, btn.x, btn.y, btn.w, btn.h,
            Color(0.25, 0.82, 0.75, hover and 1.0 or 0.85))
        local apKey = "N"
        if rawget(_G, "Button") ~= nil then
            local ControlsHelp = require("Input.ControlsHelp")
            local GeneralActions = require("Input.ActionBindings.GeneralActions")
            apKey = ControlsHelp.keyOf(GeneralActions.AutoPilotToggle) or "N"
        end
        text('RobotoMedium', string.format("SET DESTINATION  (%s)", apKey), 12, btn.x, btn.y, btn.w, btn.h, TEXT, 0.5)
        state.destBtnRect = btn
    end
end

--- Right-click context menu on a star system.
---@param state GalaxyMapState
function GalaxyMap:drawContextMenu(state)
    state.menuItems = nil
    local menu = state.contextMenu
    if not menu or not state.galaxy then return end
    local system = state.galaxy.systems[menu.systemId]
    if not system then
        state.contextMenu = nil
        return
    end

    local id = menu.systemId
    local route = previewRoute(state, state.galaxy, state.currentId, id)
    local game = Meridian
    local canJump = false
    if game and game.canDriveJump then
        local ok = game:canDriveJump(id)
        canJump = ok == true
    end

    ---@type { label: string, enabled: boolean, action: fun() }[]
    local entries = {}
    entries[#entries + 1] = {
        label = id == state.currentId and "Set Destination (here)" or (route and "Set Destination" or "Set Destination (no route)"),
        enabled = route ~= nil and #route > 0,
        action = function() setDestination(state, route) end,
    }
    if canJump then
        entries[#entries + 1] = {
            label = "Jump Drive Here",
            enabled = true,
            action = function()
                Sfx.play("ui_confirm", 0.75)
                state.contextMenu = nil
                game:engageJumpDrive(id)
            end,
        }
    end
    entries[#entries + 1] = {
        label = "Inspect System",
        enabled = true,
        action = function()
            Sfx.play("ui_click", 0.65)
            state.selectedId = id
            state.route = copyRoute(route)
            state.contextMenu = nil
        end,
    }
    if game and game.course and #game.course > 0 then
        entries[#entries + 1] = {
            label = "Clear Course",
            enabled = true,
            action = function()
                Sfx.play("ui_click", 0.65)
                game:setCourse({})
                state.course = nil
                state.contextMenu = nil
            end,
        }
    end

    -- 4X/RTS Fleet Dispatch orders for the active PlayerArmy fleet
    local PlayerArmy = require("Modules.NPC.PlayerArmy")
    local fleet = PlayerArmy:selectedFleet()
    if fleet and #fleet.ships > 0 then
        local orders = {
            { key = "garrison", label = "Fleet: Garrison" },
            { key = "patrol",   label = "Fleet: Patrol" },
            { key = "raid",     label = "Fleet: Raid" },
            { key = "invade",   label = "Fleet: Invade" },
        }
        for _, ord in ipairs(orders) do
            entries[#entries + 1] = {
                label = string.format("%s (%s)", ord.label, fleet.name),
                enabled = true,
                action = function()
                    local ok, err = PlayerArmy:dispatch(fleet.id, id, ord.key, state.galaxy)
                    if ok then
                        Sfx.play("ui_confirm", 0.75)
                        if game and game.notify then
                            game:notify(string.format("%s dispatched to %s (%s).",
                                fleet.name, system.name, Copy.fleetOrderLabel(ord.key)), { 0.35, 0.90, 0.96 })
                        end
                        if game and game.syncArmyShips then game:syncArmyShips() end
                    elseif game and game.notify then
                        Sfx.play("ui_error", 0.7)
                        game:notify("Dispatch failed: " .. tostring(err), { 1.0, 0.4, 0.3 })
                    end
                    state.contextMenu = nil
                end,
            }
        end
    end

    local menuW = 248
    local headerH = 26
    local itemH = 26
    local pad = 6
    local menuH = pad * 2 + headerH + 6 + #entries * itemH
    local winW, winH = Window:width(), Window:height()
    local mx = math.max(8, math.min(winW - menuW - 8, menu.x + 4))
    local my = math.max(8, math.min(winH - menuH - 8, menu.y + 4))

    DrawEx.SimpleRect(mx, my, menuW, menuH, Color(0.025, 0.045, 0.080, 0.96))
    DrawEx.SimpleBorder(1, mx, my, menuW, menuH, Color(0.38, 0.56, 0.74, 0.45))

    local headerFont = Cache.Font("RobotoMedium", EdgeStyle.screenFontSize(13))
    local itemFont = Cache.Font("RobotoMedium", EdgeStyle.screenFontSize(12))
    local cy = my + pad
    text('RobotoMedium', EdgeStyle.truncate(system.name, headerFont, menuW - 20), 13,
        mx + 10, cy, menuW - 20, headerH, TEAL)
    cy = cy + headerH
    DrawEx.SimpleRect(mx + 8, cy + 2, menuW - 16, 1, Color(1, 1, 1, 0.10))
    cy = cy + 6

    local mp = Input:mouse():position()
    ---@type { x: number, y: number, w: number, h: number, enabled: boolean, action: fun() }[]
    local hitList = {}
    for _, e in ipairs(entries) do
        local r = { x = mx + 4, y = cy, w = menuW - 8, h = itemH, enabled = e.enabled, action = e.action }
        local hover = e.enabled and inRect(mp.x, mp.y, r)
        if hover then
            DrawEx.SimpleRect(r.x, r.y, r.w, r.h, Color(0.25, 0.82, 0.75, 0.24))
        end
        text('RobotoMedium', EdgeStyle.truncate(e.label, itemFont, r.w - 16), 12,
            r.x + 8, r.y, r.w - 16, r.h, e.enabled and TEXT or DIM)
        hitList[#hitList + 1] = r
        cy = cy + itemH
    end
    state.menuItems = hitList
end

return GalaxyMap
