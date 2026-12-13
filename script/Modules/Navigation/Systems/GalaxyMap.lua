local DrawEx = require("UI.DrawEx")
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
local MapLabels = require("UI.MapLabels")
local MapFrame = require("UI.MapFrame")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local Polities = require("Modules.NPC.Polities")
local Factions = require("Modules.NPC.Factions")
local SystemSurveyLog = require("Modules.Exploration.Managers.SystemSurveyLog")
local ItemTiers = require("Shared.Definitions.ItemTiers")
local Sfx = require("Shared.Audio.Sfx")

--- Galaxy Map: the galaxy's star systems from above (universe X/Z) and the
--- jump-gate links between them. Each system sits in a disc of its owner's
--- colour (a realm's or a pirate clan's, Modules/NPC/Polities.lua), the
--- links inside one territory in that colour too. Click or hover a system to
--- inspect its factions, stations, and logged resources; right-click for
--- navigation actions (Set Destination, Jump Drive, Clear Course).
---@class GalaxyMap
local GalaxyMap = {}

local PICK_RADIUS = 18 -- pixels

local COLORS = {
    background = Color(0.016, 0.024, 0.04, 1.0),
    link       = Color(1.0, 1.0, 1.0, 0.14),
    routeLink  = Color(0.25, 0.82, 0.75, 0.9),
    system     = { 0.85, 0.88, 0.95 },
    visited    = { 0.45, 0.75, 1.0 },
    current    = { 0.3, 1.0, 0.4 },
    route      = { 1.0, 0.8, 0.3 },
    selected   = { r = 1.0, g = 0.3, b = 0.3, a = 1.0 },
    hovered    = { r = 0.25, g = 0.82, b = 0.75, a = 0.92 },
}

---@return table state
function GalaxyMap:create()
    return {
        enabled     = false,
        galaxy      = nil,   ---@type Galaxy|nil
        currentId   = 1,
        visited     = {},    ---@type table<integer, boolean>
        selectedId  = nil,   ---@type integer|nil
        hoveredId   = nil,   ---@type integer|nil
        route       = nil,   ---@type integer[]|nil route to the selection (systems after the current one)
        course      = nil,   ---@type integer[]|nil the route the ship is following
        contextMenu = nil,   ---@type table|nil { systemId, x, y }
        menuItems   = nil,   ---@type table[]|nil hit rects from drawContextMenu
        destBtnRect = nil,   ---@type table|nil hit rect for SET DESTINATION button on info card
        centerX     = 0,
        centerZ     = 0,
        panX        = 0,
        panY        = 0,
        zoom        = 1,
        zoomTarget  = 1,
        zoomSpeed   = 0.15,
        dragging    = false,
        rDownX      = nil,
        rDownY      = nil,
        rDragged    = false,
        lastMouseX  = 0,
        lastMouseY  = 0,
    }
end

--- Show the galaxy, centred and fitted to the window.
---@param state table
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
    state.contextMenu = nil
    state.menuItems = nil
    state.destBtnRect = nil
    state.rDownX, state.rDownY, state.rDragged = nil, nil, false
    if Meridian then SystemSurveyLog:recordSystemVisit(Meridian) end

    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for _, system in ipairs(galaxy.systems) do
        local p = system.position
        minX, maxX = math.min(minX, p.x), math.max(maxX, p.x)
        minZ, maxZ = math.min(minZ, p.z), math.max(maxZ, p.z)
    end
    state.centerX, state.centerZ = (minX + maxX) / 2, (minZ + maxZ) / 2
    state.panX, state.panY = 0, 0
    local span = math.max(maxX - minX, maxZ - minZ, 1)
    state.zoom = math.min(Window:width(), Window:height()) * 0.8 / span
    state.zoomTarget = state.zoom
    state.minZoom = state.zoom * 0.2
    state.maxZoom = state.zoom * 50
end

--- Forget the systems visited (a new game).
---@param state table
function GalaxyMap:reset(state)
    state.visited = {}
    state.course = nil
    state.contextMenu = nil
end

---@param state table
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
local function hostilityOf(system)
    return system.hostility and Config.game.hostility.levels[system.hostility] or nil
end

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

local function inRect(mx, my, r)
    return r and mx >= r.x and mx <= r.x + r.w and my >= r.y and my <= r.y + r.h
end

local function setDestination(state, route)
    if not route or #route == 0 then return end
    local game = Meridian
    if not game then return end
    Sfx.play("ui_confirm", 0.75)
    game:setCourse(route)
    state.course = route
    state.contextMenu = nil
    game.mapMode = 0
    state.enabled = false
    game.mapClosedFrame = true
end

---@param state table
---@param dt number
function GalaxyMap:updateInput(state, dt)
    if not state.enabled or not state.galaxy then return end

    local MapActions = require("Input.ActionBindings.MapActions")
    MapActions.Zoom:update(dt)
    MapActions.Pan:update(dt)
    MapActions.Drag:update(dt)
    MapActions.Select:update(dt)

    local scrollY = MapActions.Zoom:get()
    if math.abs(scrollY) > 0.001 then
        state.zoomTarget = Math.Clamp(state.zoomTarget * math.exp(state.zoomSpeed * scrollY),
            state.minZoom, state.maxZoom)
    end
    local logCurrent, logTarget = math.log(state.zoom), math.log(state.zoomTarget)
    if math.abs(logTarget - logCurrent) > 0.0001 then
        state.zoom = math.exp(logCurrent + (logTarget - logCurrent) * math.min(1, 12 * dt))
    else
        state.zoom = state.zoomTarget
    end

    local mouse = Input:mouse()
    local mp = mouse:position()

    -- Track right-click vs right-drag pan
    if mouse:isPressed(MouseControl.Right) then
        state.rDownX, state.rDownY, state.rDragged = mp.x, mp.y, false
    end
    if MapActions.Pan:isDown() or MapActions.Drag:isDown() then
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
        if not state.rDragged then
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

    -- Hover preview (suppressed while dragging or over an open context menu)
    if state.contextMenu or state.dragging then
        state.hoveredId = nil
    else
        local hov = pickSystem(state, mp.x, mp.y)
        state.hoveredId = hov and hov.id or nil
    end

    -- Left-click: handle context menu items first, then info-card Set Destination button, then system pick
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
        if state.destBtnRect and inRect(mp.x, mp.y, state.destBtnRect) then
            setDestination(state, state.destBtnRect.route)
            return
        end
        local best = pickSystem(state, mp.x, mp.y)
        state.selectedId = best and best.id or nil
        state.route = best and GalaxyGenerator:route(state.galaxy, state.currentId, best.id) or nil
        if best then Sfx.play("ui_click", 0.6) end
    end
end

--- The route the map shows: the one to the selection, else the course.
local function shownRoute(state)
    if state.selectedId then return state.route end
    return state.course
end

---@param state table
---@param x number
---@param y number
---@param sx number
---@param sy number
function GalaxyMap:draw(state, x, y, sx, sy)
    if not state.enabled or not state.galaxy then return end
    local galaxy = state.galaxy
    local cx, cy = x + sx / 2, y + sy / 2

    DrawEx.SimpleRect(x, y, sx, sy, COLORS.background)
    -- (Title, controls: MapFrame, drawn over the map by the game state)

    -- Which systems and links are on the shown route
    local route = shownRoute(state)
    local onRoute, routeLinks = {}, {}
    if route then
        local from = state.currentId
        for _, id in ipairs(route) do
            onRoute[id] = true
            local link = GalaxyGenerator:linkBetween(galaxy, from, id)
            if link then routeLinks[link.id] = true end
            from = id
        end
    end

    -- Territories: a disc in the owner's colour round each system, as
    -- strong as its hold
    for _, system in ipairs(galaxy.systems) do
        local owner = Polities:ownerOf(system.id)
        if owner then
            local px, py = toScreen(state, system, cx, cy)
            local c = owner.color
            DrawEx.Circle(px, py, 26, Color(c[1], c[2], c[3], 0.08 + 0.14 * Polities:controlOf(system.id)))
        end
    end

    -- Links; inside one territory in its colour
    for _, link in ipairs(galaxy.links) do
        local ax, ay = toScreen(state, galaxy.systems[link.a], cx, cy)
        local bx, by = toScreen(state, galaxy.systems[link.b], cx, cy)
        local color = routeLinks[link.id] and COLORS.routeLink or COLORS.link
        local ownerA, ownerB = Polities:ownerOf(link.a), Polities:ownerOf(link.b)
        if not routeLinks[link.id] and ownerA and ownerA == ownerB then
            color = Color(ownerA.color[1], ownerA.color[2], ownerA.color[3], 0.55)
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
            DrawEx.Ring(hx, hy, r, { r = 0.4, g = 1.0, b = 0.6, a = 0.35 }, false)
        end
    end

    -- Where the bounty contracts' targets are (the hardest one per system)
    local bountyIn = {}
    for _, k in ipairs(BountyBoard.contracts) do
        if k.systemId and not k.revenge and (not bountyIn[k.systemId] or k.tier > bountyIn[k.systemId].tier) then
            bountyIn[k.systemId] = k
        end
    end

    -- Where station contracts are to be handed in (the first per system)
    local contractIn = {}
    for _, k in ipairs(ContractBoard.contracts) do
        local _, _, system = ContractBoard.handInAt(k)
        if system and not contractIn[system] then contractIn[system] = k end
    end

    -- Systems; their names are placed after the loop, clear of each other
    local labels = MapLabels.begin()
    local hereX, hereY
    for _, system in ipairs(galaxy.systems) do
        local px, py = toScreen(state, system, cx, cy)
        if px > x - 50 and px < x + sx + 50 and py > y - 50 and py < y + sy + 50 then
            -- Coloured by hostility; visited systems bigger, where you
            -- are biggest with a green ring, the route ringed in yellow
            local level = hostilityOf(system)
            local c = level and level.color or COLORS.system
            local size = state.visited[system.id] and 8 or 6
            if system.id == state.currentId then size = 10 end
            DrawEx.Rect(px - size / 2, py - size / 2, size, size, Color(c[1], c[2], c[3], 1.0))
            if system.id == state.currentId then
                hereX, hereY = px, py
            elseif onRoute[system.id] then
                DrawEx.Ring(px, py, size + 4, { r = 1.0, g = 0.8, b = 0.3, a = 0.9 }, false)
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
                DrawEx.Ring(px, py, size + 14, { r = tc[1], g = tc[2], b = tc[3], a = 0.9 }, false)
            end
            -- A station contract is handed in here: a ring in its kind's colour
            local job = contractIn[system.id]
            if job then
                local kc = ContractBoard.kindColor(job.kind)
                DrawEx.Ring(px, py, size + 19, { r = kc[1], g = kc[2], b = kc[3], a = 0.8 }, false)
            end
            local label = system.name
            MapLabels.add(labels, {
                text = label, x = px, y = py, anchor = size / 2 + 2, size = 11,
                -- The selection, hover, and where you are always; then the route
                always = system.id == state.selectedId or system.id == state.hoveredId or system.id == state.currentId,
                priority = onRoute[system.id] and 50 or (state.visited[system.id] and 20 or 10),
                color = { c[1], c[2], c[3], 0.95 },
            })
        end
    end
    -- Where you are: the same cross as the system map, over everything
    if hereX then
        MapLabels.playerMarker(labels, hereX, hereY, x, y + MapFrame.barHeight, sx, sy - MapFrame.barHeight)
    end
    MapLabels.draw(labels, x, y + MapFrame.barHeight, sx, sy - MapFrame.barHeight)

    self:drawLegend(x + 44, y + MapFrame.barHeight + 40, state)
    self:drawInfo(state, x + sx, y + MapFrame.barHeight + 40)
    self:drawContextMenu(state)
end

local TEXT = { 0.89, 0.91, 0.93 }
local SUB = { 0.76, 0.79, 0.82 }
local DIM = { 0.55, 0.58, 0.62 }
local TEAL = { 0.25, 0.82, 0.75 }

local function text(font, s, size, x, y, w, h, rgb, alignX)
    DrawEx.TextAlpha(font, s, size, x, y, w, h, rgb[1], rgb[2], rgb[3], 1, alignX or 0, 0.5)
end

--- What the colours mean, top left: who holds what, then the hostility key.
function GalaxyMap:drawLegend(x, y, state)
    local ty = y
    local powers = {}
    for _, p in ipairs(Polities.list) do
        if Polities:heldBy(p.id) > 0 then powers[#powers + 1] = p end
    end
    if #powers > 0 then
        text('RobotoMedium', "TERRITORY", 10, x, ty, 200, 14, DIM)
        ty = ty + 24
        for _, p in ipairs(powers) do
            local c = p.color
            DrawEx.Circle(x + 4, ty + 10, 4, Color(c[1], c[2], c[3], 1))
            text('Roboto', p.short, 13, x + 16, ty, 150, 20, SUB)
            text('FiraMono', tostring(Polities:heldBy(p.id)), 13, x + 16, ty, 160, 20, TEXT, 1)
            ty = ty + 24
        end
        ty = ty + 16
    end

    local levels = Config.game.hostility.levels
    -- Level 0 (Peaceful) only where a start put it: list it then
    local first = 1
    if levels[0] and state and state.galaxy then
        for _, system in ipairs(state.galaxy.systems) do
            if system.hostility == 0 then first = 0 break end
        end
    end
    text('RobotoMedium', "HOSTILITY", 10, x, ty, 200, 14, DIM)
    ty = ty + 24
    for i = first, #levels do
        local level = levels[i]
        local c = level.color
        DrawEx.SimpleRect(x, ty + 6, 8, 8, Color(c[1], c[2], c[3], 1))
        text('Roboto', level.name, 13, x + 16, ty, 160, 20, SUB)
        ty = ty + 24
    end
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
---@param state table
---@param right number the map's right edge
---@param y number
function GalaxyMap:drawInfo(state, right, y)
    state.destBtnRect = nil
    local galaxy = state.galaxy
    local previewing = state.hoveredId ~= nil and state.hoveredId ~= state.selectedId
    local id = state.hoveredId or state.selectedId or (state.course and state.course[#state.course])
    if not id then return end

    local system = galaxy.systems[id]
    if not system then return end
    local route
    if previewing then
        route = id ~= state.currentId and GalaxyGenerator:route(galaxy, state.currentId, id) or nil
    elseif state.selectedId then
        route = state.route
    else
        route = state.course
    end

    local survey = SystemSurveyLog:get(id)
    local isVisited = state.visited[id] or (survey and survey.visited) or (id == state.currentId)
    local stations = SystemSurveyLog:stationsIn(id)
    local resources = SystemSurveyLog:resourcesIn(id)
    local obsFactions = SystemSurveyLog:factionsIn(id)

    -- Dynamic card height so stations and logged resources fit cleanly
    local estH = 290
        + math.max(1, math.min(5, #stations)) * 20 + 30
        + math.max(1, math.min(8, #resources)) * 20 + 36
        + (#obsFactions > 0 and 22 or 0)
        + ((route and id ~= state.currentId) and 48 or 0)
    local maxH = math.max(360, Window:height() - y - 24)
    local x, w = MapFrame.sidePanel(right, y - 24, math.min(maxH, estH))
    local ty = y

    local kicker = previewing and "SYSTEM" or (state.selectedId and "SELECTED" or "COURSE")
    text('RobotoMedium', kicker, 10, x, ty, w, 14, TEAL)
    text('FiraMono', isVisited and "VISITED" or "UNCHARTED", 10, x, ty, w, 14, isVisited and TEAL or DIM, 1)
    ty = ty + 20
    text('RobotoMedium', system.name, 24, x, ty, w, 32, TEXT)
    ty = ty + 34

    local level = hostilityOf(system)
    if level then
        DrawEx.Circle(x + 4, ty + 9, 4, Color(level.color[1], level.color[2], level.color[3], 1))
        text('Roboto', level.name, 13, x + 16, ty, w, 18, SUB)
        ty = ty + 22
    end
    local held, heldColor = Polities:describe(id)
    if held then
        text('Roboto', held, 12, x, ty, w, 18, heldColor or DIM)
        ty = ty + 20
    end
    if #obsFactions > 0 then
        local fnames = {}
        for _, fid in ipairs(obsFactions) do
            fnames[#fnames + 1] = Factions.name(fid)
        end
        text('Roboto', "Factions: " .. table.concat(fnames, ", "), 11, x, ty, w, 18, SUB)
        ty = ty + 20
    end

    ty = ty + 4
    DrawEx.SimpleRect(x, ty, w, 1, Color(1, 1, 1, 0.08))
    ty = ty + 10

    local function row(label, value, color)
        text('Roboto', label, 12, x, ty, w, 20, SUB)
        text('FiraMono', value, 12, x, ty, w, 20, color or TEXT, 1)
        ty = ty + 22
    end
    local function note(s, color)
        text('Roboto', s, 12, x, ty, w, 18, color or DIM)
        ty = ty + 20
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
        if worstLevel and #route > 1 then row("Worst stop", worstLevel.name, worstLevel.color) end
    end
    row("Gate links", tostring(#system.links))

    -- The jump drive, for a capital that has one
    local game = Meridian
    local driveText, driveColor = nil, nil
    if game and game.jumpDriveLine then driveText, driveColor = game:jumpDriveLine(id) end
    if driveText then note(driveText, driveColor) end

    -- Stations section
    ty = ty + 6
    DrawEx.SimpleRect(x, ty, w, 1, Color(1, 1, 1, 0.08))
    ty = ty + 10
    text('RobotoMedium', "STATIONS", 10, x, ty, w, 14, DIM)
    ty = ty + 18
    if not isVisited and #stations == 0 then
        note("Uncharted — visit system to scan")
    elseif #stations == 0 then
        note("No stations recorded")
    else
        local shown = math.min(5, #stations)
        for i = 1, shown do
            local st = stations[i]
            local tag = st.archetype and ARCHETYPE_LABEL[st.archetype] or (st.hideout and "Hideout" or "Station")
            text('Roboto', st.name or "Station", 12, x, ty, w - 76, 18, TEXT)
            text('FiraMono', tag, 10, x, ty, w, 18, DIM, 1)
            ty = ty + 20
        end
        if #stations > shown then
            note(string.format("+%d more stations", #stations - shown))
        end
    end

    -- Logged Resources section
    ty = ty + 6
    DrawEx.SimpleRect(x, ty, w, 1, Color(1, 1, 1, 0.08))
    ty = ty + 10
    text('RobotoMedium', "LOGGED RESOURCES", 10, x, ty, w, 14, DIM)
    ty = ty + 18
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
            text('RobotoMedium', r.item.displayName, 12, x, ty, w - 80, 18, rgb)
            text('FiraMono', rightTxt, 10, x, ty, w, 18, SUB, 1)
            ty = ty + 20
        end
        if #resources > shown then
            note(string.format("+%d more resources", #resources - shown))
        end
    end

    -- Clickable Set Destination button + hint
    if route and id ~= state.currentId then
        ty = ty + 10
        local mp = Input:mouse():position()
        local btn = { x = x, y = ty, w = w, h = 28, route = route, id = id }
        local hover = inRect(mp.x, mp.y, btn)
        DrawEx.SimpleRect(btn.x, btn.y, btn.w, btn.h,
            Color(0.25, 0.82, 0.75, hover and 0.34 or 0.20))
        DrawEx.SimpleBorder(1, btn.x, btn.y, btn.w, btn.h,
            Color(0.25, 0.82, 0.75, hover and 1.0 or 0.85))
        text('RobotoMedium', "SET DESTINATION  (N)", 12, btn.x, btn.y, btn.w, btn.h, TEXT, 0.5)
        state.destBtnRect = btn
    end
end

--- Right-click context menu on a star system.
---@param state table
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
    local route = id ~= state.currentId and GalaxyGenerator:route(state.galaxy, state.currentId, id) or nil
    local game = Meridian
    local canJump = false
    if game and game.canDriveJump then
        local ok = game:canDriveJump(id)
        canJump = ok == true
    end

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
            state.route = route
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

    local menuW = 200
    local headerH = 26
    local itemH = 26
    local pad = 6
    local menuH = pad * 2 + headerH + 6 + #entries * itemH
    local winW, winH = Window:width(), Window:height()
    local mx = math.max(8, math.min(winW - menuW - 8, menu.x + 4))
    local my = math.max(8, math.min(winH - menuH - 8, menu.y + 4))

    DrawEx.SimpleRect(mx, my, menuW, menuH, Color(0.025, 0.045, 0.080, 0.96))
    DrawEx.SimpleBorder(1, mx, my, menuW, menuH, Color(0.38, 0.56, 0.74, 0.45))

    local cy = my + pad
    text('RobotoMedium', system.name, 13, mx + 10, cy, menuW - 20, headerH, TEAL)
    cy = cy + headerH
    DrawEx.SimpleRect(mx + 8, cy + 2, menuW - 16, 1, Color(1, 1, 1, 0.10))
    cy = cy + 6

    local mp = Input:mouse():position()
    local hitList = {}
    for _, e in ipairs(entries) do
        local r = { x = mx + 4, y = cy, w = menuW - 8, h = itemH, enabled = e.enabled, action = e.action }
        local hover = e.enabled and inRect(mp.x, mp.y, r)
        if hover then
            DrawEx.SimpleRect(r.x, r.y, r.w, r.h, Color(0.25, 0.82, 0.75, 0.24))
        end
        text('RobotoMedium', e.label, 12, r.x + 8, r.y, r.w - 16, r.h, e.enabled and TEXT or DIM)
        hitList[#hitList + 1] = r
        cy = cy + itemH
    end
    state.menuItems = hitList
end

return GalaxyMap
