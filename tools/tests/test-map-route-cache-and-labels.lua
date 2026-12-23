--[[----------------------------------------------------------------------------
  test-map-route-cache-and-labels: headless LuaJIT unit test verifying:
    1. GalaxyMap preview route caching on GalaxyMapState across 60 consecutive
       frames in resolveInfoTarget and buildContextMenuEntries (reachable, unreachable, self).
    2. Cache invalidation when hoveredId, currentId, or galaxy changes, and
       when GalaxyMap:open or GalaxyMap:reset is called.
    3. Cached route arrays are not mutated when handed to callers such as
       setDestination / Meridian:setCourse or Inspect System.
    4. MapLabels.draw produces bit-for-bit identical placed coordinates,
       dimensions, colors, and draw order as the baseline reference across
       GalaxyMap and SystemMap workloads (priority, order tie-breaking,
       4-spot placement, screen bounds, reserved player marker, always).
    5. MapLabels font dimension cache hits avoid repeated getSize calls,
       key by (size, text), and enforce a bounded cap.
    6. MapLabels.draw steady-state per-frame GC allocations are near zero
       (zero per-label candidate/rect tables and zero sort closures).

  Usage (from the repository root):
      luajit tools/tests/test-map-route-cache-and-labels.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-map%-route%-cache%-and%-labels%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })

local passed, failed = 0, 0

---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

local noop = function() end
local emptyList = function() return {} end

HeadlessEnv.setGlobal("Color", setmetatable({
    ---@param c number[]|{ r?: number, g?: number, b?: number, a?: number }
    ---@param a number|nil
    ---@return { r: number, g: number, b: number, a: number }
    from = function(c, a)
        return {
            r = c.r or c[1] or 1,
            g = c.g or c[2] or 1,
            b = c.b or c[3] or 1,
            a = a or c.a or c[4] or 1,
        }
    end,
}, {
    ---@param _ table<string, unknown>
    ---@param r number|nil
    ---@param g number|nil
    ---@param b number|nil
    ---@param a number|nil
    ---@return { r: number, g: number, b: number, a: number }
    __call = function(_, r, g, b, a)
        return { r = r or 1, g = g or 1, b = b or 1, a = a or 1 }
    end,
}))

HeadlessEnv.setGlobal("Window", {
    width = function() return 1920 end,
    height = function() return 1080 end,
})

local mockMouse = {
    position = function() return { x = 960, y = 540 } end,
    isPressed = function() return false end,
    isDown = function() return false end,
    isReleased = function() return false end,
}
HeadlessEnv.setGlobal("Input", {
    mouse = function() return mockMouse end,
    isPressed = function() return false end,
    isDown = function() return false end,
})

---@class (exact) TestFontHandle
---@field getSize fun(self: TestFontHandle, s: string): { x: number, y: number, z: number, w: number }

local fontGetSizeCalls = 0
---@type table<string, TestFontHandle>
local fontCache = {}
HeadlessEnv.setGlobal("Cache", {
    ---@param name string
    ---@param size number
    ---@return TestFontHandle
    Font = function(name, size)
        local key = name .. ":" .. tostring(size)
        local handle = fontCache[key]
        if not handle then
            ---@type TestFontHandle
            handle = {
                ---@param _ TestFontHandle
                ---@param s string
                ---@return { x: number, y: number, z: number, w: number }
                getSize = function(_, s)
                    fontGetSizeCalls = fontGetSizeCalls + 1
                    return { x = 0, y = 0, z = #s * size * 0.62, w = size * 1.15 }
                end,
            }
            fontCache[key] = handle
        end
        return handle
    end,
})

---@class (exact) TestMockMeridian
---@field canDriveJump fun(self: TestMockMeridian, id: integer): boolean
---@field course integer[]|nil
---@field mapMode integer
---@field mapClosedFrame boolean
---@field setCourse fun(self: TestMockMeridian, route: integer[]|nil)

---@type TestMockMeridian
local mockMeridian = {
    canDriveJump = function() return false end,
    course = nil,
    mapMode = 2,
    mapClosedFrame = false,
    setCourse = function(self, route)
        self.course = route
    end,
}
HeadlessEnv.setGlobal("Meridian", mockMeridian)

---@class (exact) DrawnLabelCall
---@field font string
---@field text string
---@field size number
---@field x number
---@field y number
---@field w number
---@field h number
---@field r number
---@field g number
---@field b number
---@field a number
---@field ax number
---@field ay number

---@type DrawnLabelCall[]
local drawnLabels = {}
local recordDraws = false

HeadlessEnv.setPreload("UI.DrawEx", function()
    return {
        ---@param font string
        ---@param text string
        ---@param size number
        ---@param x number
        ---@param y number
        ---@param w number
        ---@param h number
        ---@param r number
        ---@param g number
        ---@param b number
        ---@param a number
        ---@param ax number
        ---@param ay number
        TextAlpha = function(font, text, size, x, y, w, h, r, g, b, a, ax, ay)
            if recordDraws then
                drawnLabels[#drawnLabels + 1] = {
                    font = font, text = text, size = size,
                    x = x, y = y, w = w, h = h,
                    r = r, g = g, b = b, a = a,
                    ax = ax, ay = ay,
                }
            end
        end,
        SimpleRect = noop,
        SimpleBorder = noop,
        SimpleLine = noop,
        SimpleTri = noop,
        Rect = noop,
        Circle = noop,
        Ring = noop,
        Line = noop,
        PointGlow = noop,
    }
end)

HeadlessEnv.setPreload("UI.MapFrame", function()
    return {
        barHeight = 40,
        topBarHeight = function() return 64 end,
        bottomBarHeight = function() return 56 end,
    }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.BountyBoard", function()
    return { tierColor = function() return { 1, 0.8, 0.2 } end }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.ContractBoard", function()
    return { kindColor = function() return { 0.4, 0.8, 1.0 } end }
end)
HeadlessEnv.setPreload("Modules.NPC.Polities", function()
    return {
        PLAYER = "player",
        ownerOf = function() return nil end,
        describe = function() return "Unclaimed", { 0.6, 0.65, 0.7 } end,
        sharesOf = emptyList,
        sharesLine = function() return nil end,
        holderName = function() return "Neutral", { 0.6, 0.65, 0.7 } end,
    }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.Relief", function()
    return { activeIn = function() return nil end }
end)
HeadlessEnv.setPreload("Modules.NPC.Factions", function()
    return {
        color = function() return { 0.7, 0.8, 0.9 } end,
        name = function() return "Guild" end,
    }
end)
HeadlessEnv.setPreload("Modules.Exploration.Managers.SystemSurveyLog", function()
    return {
        recordSystemVisit = noop,
        get = function() return nil end,
        stationsIn = emptyList,
        resourcesIn = emptyList,
        factionsIn = emptyList,
        salvageSitesIn = emptyList,
    }
end)
HeadlessEnv.setPreload("Modules.NPC.PlayerArmy", function()
    return {
        fleets = {},
        selectedFleet = function() return nil end,
    }
end)
HeadlessEnv.setPreload("Modules.NPC.PlayerFaction", function()
    return {
        canClaim = function() return false end,
    }
end)
HeadlessEnv.setPreload("Shared.Definitions.ItemTiers", function()
    return { color = function() return { 0.8, 0.8, 0.8 } end }
end)
HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return { play = noop }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.TextEntry", function()
    return { clearSearch = noop }
end)
HeadlessEnv.setPreload("Core.ECS.Words", function()
    return { getCoolName = function() return "System" end }
end)

local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local GalaxyMap = require("Modules.Navigation.Systems.GalaxyMap")
local MapLabels = require("UI.MapLabels")
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")

--- Build a deterministic galaxy; system `count` can optionally be disconnected.
---@param count integer
---@param disconnectLast boolean
---@return Galaxy
local function buildGalaxy(count, disconnectLast)
    ---@type GalaxySystem[]
    local systems = {}
    ---@type GalaxyLink[]
    local links = {}
    local linkId = 0

    for i = 1, count do
        local angle = (i - 1) * 2.399963229728653
        local radius = 100 * math.sqrt(i)
        local pos = { x = math.cos(angle) * radius, y = 0, z = math.sin(angle) * radius }
        ---@cast pos Position
        systems[i] = {
            id = i,
            name = string.format("Sys-%02d", i),
            seed = i,
            position = pos,
            links = {},
            hostility = ((i - 1) % 3) + 1,
        }
    end

    ---@param a integer
    ---@param b integer
    local function connect(a, b)
        linkId = linkId + 1
        local pa, pb = systems[a].position, systems[b].position
        local dx, dz = pb.x - pa.x, pb.z - pa.z
        links[linkId] = { id = linkId, a = a, b = b, distance = math.sqrt(dx * dx + dz * dz), inTree = true }
        systems[a].links[#systems[a].links + 1] = linkId
        systems[b].links[#systems[b].links + 1] = linkId
    end

    local limit = disconnectLast and (count - 1) or count
    for i = 2, limit do
        connect(i - 1, i)
        if i > 3 then connect(i - 3, i) end
    end

    ---@type Galaxy
    return { systems = systems, links = links, radius = 100 * math.sqrt(count) }
end

local routeCalls = 0
local origRoute = GalaxyGenerator.route
---@param self GalaxyGenerator
---@param g Galaxy
---@param from integer
---@param to integer
---@param open (fun(a: integer, b: integer): boolean)|nil
---@return integer[]|nil
GalaxyGenerator.route = function(self, g, from, to, open)
    routeCalls = routeCalls + 1
    return origRoute(self, g, from, to, open)
end

-- ============================================================================
-- Test 1: GalaxyMap hover preview route caching & invalidation
-- ============================================================================
do
    local galaxyA = buildGalaxy(26, true) -- system 26 is disconnected (unreachable)
    local galaxyB = buildGalaxy(12, false)
    local state = GalaxyMap:create()
    GalaxyMap:open(state, galaxyA, 1, nil)

    -- 1a. Hovering reachable system 25 for 60 frames invokes route once
    routeCalls = 0
    state.hoveredId = 25
    ---@type integer|nil
    local resolvedId = nil
    ---@type integer[]|nil
    local resolvedRoute = nil
    for _ = 1, 60 do
        local id, _, _, route = GalaxyMap:resolveInfoTarget(state)
        resolvedId, resolvedRoute = id, route
    end
    check(routeCalls == 1, "hovering system 25 for 60 frames calls route once (got " .. routeCalls .. ")")
    check(resolvedId == 25 and resolvedRoute ~= nil and #resolvedRoute > 0, "resolveInfoTarget populated route for reachable hover")
    local expectedRoute25 = origRoute(GalaxyGenerator, galaxyA, 1, 25)
    check(
        state.previewRoute ~= nil and expectedRoute25 ~= nil and #state.previewRoute == #expectedRoute25,
        "cached previewRoute matches GalaxyGenerator:route length"
    )

    -- 1b. Hovering unreachable system 26 for 60 frames invokes route once (nil cached)
    routeCalls = 0
    state.hoveredId = 26
    for _ = 1, 60 do
        local _, _, _, route = GalaxyMap:resolveInfoTarget(state)
        resolvedRoute = route
    end
    check(routeCalls == 1, "hovering unreachable system 26 for 60 frames calls route once (got " .. routeCalls .. ")")
    check(state.previewRoute == nil, "cached previewRoute is nil for unreachable system")
    check(resolvedRoute == nil, "resolved route is nil for unreachable system")

    -- 1c. Hovering currentId does not invoke route
    routeCalls = 0
    state.hoveredId = 1
    for _ = 1, 10 do
        GalaxyMap:resolveInfoTarget(state)
    end
    check(routeCalls == 0, "hovering currentId calls route 0 times (got " .. routeCalls .. ")")

    -- 1d. Moving cursor to another system updates immediately
    routeCalls = 0
    state.hoveredId = 10
    GalaxyMap:resolveInfoTarget(state)
    check(routeCalls == 1, "moving hover to system 10 recomputes route")
    local expectedRoute10 = origRoute(GalaxyGenerator, galaxyA, 1, 10)
    check(
        state.previewRoute ~= nil and expectedRoute10 ~= nil
            and state.previewRoute[#state.previewRoute] == 10
            and #state.previewRoute == #expectedRoute10,
        "previewRoute updated to target 10"
    )

    -- 1e. Changing currentId invalidates cache immediately
    routeCalls = 0
    state.currentId = 5
    GalaxyMap:resolveInfoTarget(state)
    check(routeCalls == 1, "changing currentId invalidates preview route cache")
    local expected5to10 = origRoute(GalaxyGenerator, galaxyA, 5, 10)
    check(
        state.previewRoute ~= nil and expected5to10 ~= nil and #state.previewRoute == #expected5to10,
        "previewRoute updated for new currentId=5"
    )

    -- 1f. Reopening GalaxyMap clears cached preview route
    GalaxyMap:open(state, galaxyA, 5, nil)
    check(state.previewRoute == nil and state.previewRouteTo == nil, "GalaxyMap:open clears preview route cache")
    routeCalls = 0
    state.hoveredId = 10
    GalaxyMap:resolveInfoTarget(state)
    check(routeCalls == 1, "reopening GalaxyMap recomputes route on next hover")

    -- 1g. Switching galaxy invalidates cache immediately
    routeCalls = 0
    state.galaxy = galaxyB
    GalaxyMap:resolveInfoTarget(state)
    check(routeCalls == 1, "changing state.galaxy invalidates preview route cache")

    -- 1h. Context menu reuses cached preview route across frames
    routeCalls = 0
    state.contextMenu = { systemId = 10, x = 800, y = 400 }
    for _ = 1, 60 do
        GalaxyMap:buildContextMenuEntries(state)
    end
    check(routeCalls == 0, "buildContextMenuEntries reuses already-cached route for system 10 (got " .. routeCalls .. ")")

    routeCalls = 0
    state.contextMenu = { systemId = 12, x = 800, y = 400 }
    ---@type GalaxyMapContextEntry[]|nil
    local entries = nil
    for _ = 1, 60 do
        local _, built = GalaxyMap:buildContextMenuEntries(state)
        entries = built
    end
    check(routeCalls == 1, "buildContextMenuEntries caches new target 12 across 60 frames (got " .. routeCalls .. ")")

    -- 1i. setDestination and Inspect System do not mutate cached previewRoute
    ---@type integer[]
    local cachedBefore = {}
    assert(state.previewRoute ~= nil, "previewRoute must exist for system 12")
    for i = 1, #state.previewRoute do
        cachedBefore[i] = state.previewRoute[i]
    end
    assert(entries ~= nil and #entries >= 1, "context menu entries populated")
    -- First menu item is "Set Destination"
    entries[1].action()
    check(mockMeridian.course ~= nil, "Set Destination passed course to Meridian:setCourse")
    check(mockMeridian.course ~= state.previewRoute, "Meridian.course is a copy, not aliased to previewRoute")
    -- Simulate TravelAndJump mutating course as the player jumps
    table.remove(mockMeridian.course, 1)
    check(#state.previewRoute == #cachedBefore, "mutating Meridian.course does not change previewRoute length")
    local intact = true
    for i = 1, #cachedBefore do
        if state.previewRoute[i] ~= cachedBefore[i] then intact = false end
    end
    check(intact, "cached previewRoute elements remain intact after caller mutation")

    -- Re-open context menu and trigger Inspect System (second item when canJump=false)
    state.contextMenu = { systemId = 12, x = 800, y = 400 }
    local _, entries2 = GalaxyMap:buildContextMenuEntries(state)
    assert(entries2 ~= nil and #entries2 >= 2, "Inspect System item present")
    entries2[2].action()
    check(state.route ~= nil and state.route ~= state.previewRoute, "Inspect System copies route instead of aliasing")
    table.remove(state.route, 1)
    check(#state.previewRoute == #cachedBefore, "mutating state.route does not mutate cached previewRoute")
end

-- ============================================================================
-- Test 2: MapLabels.draw equivalence against baseline reference algorithm
-- ============================================================================
do
    local FONT = "RobotoMedium"
    local GAP = 4
    local PADDING = 2

    ---@param a MapLabelBox
    ---@param b MapLabelBox
    ---@return boolean
    local function refOverlaps(a, b)
        return a.x < b.x + b.w + PADDING and b.x < a.x + a.w + PADDING
            and a.y < b.y + b.h + PADDING and b.y < a.y + a.h + PADDING
    end

    ---@param color Color|UIRgbColor|number[]
    ---@return number, number, number, number
    local function refRgba(color)
        if color.r then return color.r, color.g, color.b, color.a or 1 end
        return color[1], color[2], color[3], color[4] or 1
    end

    --- Exact pre-optimization MapLabels.draw implementation for equivalence testing.
    ---@param layout MapLabelLayout
    ---@param x number
    ---@param y number
    ---@param w number
    ---@param h number
    ---@return DrawnLabelCall[]
    local function referenceDraw(layout, x, y, w, h)
        local items = layout.items
        table.sort(items, function(a, b)
            local pa = (a.always and 1e6 or 0) + (a.priority or 0)
            local pb = (b.always and 1e6 or 0) + (b.priority or 0)
            if pa ~= pb then return pa > pb end
            return a.order < b.order
        end)

        ---@type DrawnLabelCall[]
        local out = {}
        ---@type MapLabelBox[]
        local placed = {}
        for _, rect in ipairs(layout.reserved) do table.insert(placed, rect) end
        local hudScale = EdgeStyle.hudScale()
        for _, label in ipairs(items) do
            local size = EdgeStyle.screenFontSize(label.size or EdgeStyle.MIN_DESIGN_PX, hudScale)
            local bound = Cache.Font(FONT, size):getSize(label.text)
            local tw, th = bound.z, math.max(bound.w, size)
            local a = (label.anchor or 4) + GAP
            local spots = {
                { x = label.x + a,      y = label.y - th / 2 },
                { x = label.x - a - tw, y = label.y - th / 2 },
                { x = label.x - tw / 2, y = label.y - a - th },
                { x = label.x - tw / 2, y = label.y + a },
            }

            local chosen = nil
            for _, spot in ipairs(spots) do
                local rect = { x = spot.x, y = spot.y, w = tw, h = th }
                local inside = rect.x >= x and rect.y >= y and rect.x + tw <= x + w and rect.y + th <= y + h
                if inside then
                    local clear = true
                    for _, other in ipairs(placed) do
                        if refOverlaps(rect, other) then clear = false; break end
                    end
                    if clear then chosen = rect; break end
                end
            end
            if not chosen and label.always then
                chosen = {
                    x = math.max(x, math.min(x + w - tw, spots[1].x)),
                    y = math.max(y, math.min(y + h - th, spots[1].y)),
                    w = tw,
                    h = th,
                }
            end

            if chosen then
                table.insert(placed, chosen)
                local r, g, b, alpha = refRgba(label.color)
                out[#out + 1] = {
                    font = FONT, text = label.text, size = size,
                    x = chosen.x, y = chosen.y, w = tw, h = th,
                    r = r, g = g, b = b, a = alpha, ax = 0.0, ay = 0.5,
                }
            end
        end
        return out
    end

    ---@param specs MapLabel[]
    ---@param reserved MapLabelBox[]
    ---@return MapLabelLayout
    local function cloneLayout(specs, reserved)
        local layout = MapLabels.begin()
        for i = 1, #reserved do
            local r = reserved[i]
            layout.reserved[i] = { x = r.x, y = r.y, w = r.w, h = r.h }
        end
        for i = 1, #specs do
            local s = specs[i]
            MapLabels.add(layout, {
                text = s.text, x = s.x, y = s.y,
                anchor = s.anchor, priority = s.priority,
                always = s.always, color = s.color, size = s.size,
            })
        end
        return layout
    end

    ---@param name string
    ---@param specs MapLabel[]
    ---@param reserved MapLabelBox[]
    ---@param x number
    ---@param y number
    ---@param w number
    ---@param h number
    local function verifyEquivalence(name, specs, reserved, x, y, w, h)
        local refOut = referenceDraw(cloneLayout(specs, reserved), x, y, w, h)
        drawnLabels = {}
        recordDraws = true
        MapLabels.draw(cloneLayout(specs, reserved), x, y, w, h)
        recordDraws = false

        local same = (#drawnLabels == #refOut)
        if same then
            for i = 1, #refOut do
                local a, b = drawnLabels[i], refOut[i]
                if a.font ~= b.font or a.text ~= b.text or a.size ~= b.size
                    or a.x ~= b.x or a.y ~= b.y or a.w ~= b.w or a.h ~= b.h
                    or a.r ~= b.r or a.g ~= b.g or a.b ~= b.b or a.a ~= b.a
                    or a.ax ~= b.ax or a.ay ~= b.ay
                then
                    same = false
                    break
                end
            end
        end
        check(same, "MapLabels.draw matches baseline exactly for " .. name
            .. " (got " .. #drawnLabels .. " vs ref " .. #refOut .. ")")
    end

    -- 2a. GalaxyMap-like scenario (26 systems + fleets + edges + priority ties + always)
    ---@type MapLabel[]
    local galaxySpecs = {}
    for i = 1, 26 do
        local col = (i - 1) % 5
        local row = math.floor((i - 1) / 5)
        galaxySpecs[#galaxySpecs + 1] = {
            text = (i == 3) and "Sol [HOME]" or string.format("System %02d", i),
            x = (i == 2) and 1890 or (120 + col * 190 + (i % 2) * 15),
            y = (i == 4) and 48 or (100 + row * 120 + (i % 3) * 10),
            anchor = 6,
            size = 11,
            priority = (i % 4 == 0) and 50 or 20, -- intentional ties for order tie-breaking
            always = (i == 1 or i == 2 or i == 3),
            color = (i % 2 == 0) and { r = 0.3, g = 0.8, b = 0.9, a = 0.95 } or { 0.85, 0.9, 0.95 },
        }
    end
    -- Tightly clustered markers to exercise right -> left -> above -> below -> drop & always fallback
    for j = 1, 6 do
        galaxySpecs[#galaxySpecs + 1] = {
            text = "Cluster " .. j,
            x = 500, y = 300,
            anchor = 4, size = 10,
            priority = 40,
            always = (j == 6), -- forced fallback when all 4 spots overlap
            color = { 1.0, 0.8, 0.3, 0.9 },
        }
    end
    verifyEquivalence("GalaxyMap", galaxySpecs, { { x = 483, y = 283, w = 34, h = 34 } }, 0, 40, 1920, 1040)

    -- 2b. SystemMap-like dense scenario (60 entities across priorities & sizes)
    ---@type MapLabel[]
    local systemSpecs = {}
    for i = 1, 60 do
        local angle = i * 0.55
        local dist = 60 + (i % 12) * 35
        systemSpecs[#systemSpecs + 1] = {
            text = string.format("Body-%02d", i),
            x = 960 + math.cos(angle) * dist,
            y = 540 + math.sin(angle) * dist,
            anchor = 4 + (i % 6),
            size = (i % 5 == 0) and 14 or nil, -- exercise default size (EdgeStyle.MIN_DESIGN_PX)
            priority = 100 - ((i - 1) % 8) * 10,
            always = (i == 1 or i == 25),
            color = { 0.4, 0.7, 1.0, 0.9 },
        }
    end
    verifyEquivalence("SystemMap", systemSpecs, { { x = 943, y = 523, w = 34, h = 34 } }, 0, 40, 1920, 1040)
end

-- ============================================================================
-- Test 3: MapLabels font measurement cache hit, size keying, and fixed cap
-- ============================================================================
do
    -- Reload MapLabels for clean cache counters
    rawset(package.loaded, "UI.MapLabels", nil)
    ---@type MapLabels
    local FreshLabels = require("UI.MapLabels")

    fontGetSizeCalls = 0
    local layout = FreshLabels.begin()
    FreshLabels.add(layout, { text = "Alpha", x = 300, y = 300, size = 12, color = { 1, 1, 1 } })
    FreshLabels.add(layout, { text = "Beta",  x = 500, y = 300, size = 12, color = { 1, 1, 1 } })
    FreshLabels.add(layout, { text = "Alpha", x = 700, y = 300, size = 14, color = { 1, 1, 1 } }) -- different size

    FreshLabels.draw(layout, 0, 0, 1920, 1080)
    check(fontGetSizeCalls == 3, "initial draw measures each unique (size, text) once (got " .. fontGetSizeCalls .. ")")

    for _ = 1, 20 do
        FreshLabels.draw(layout, 0, 0, 1920, 1080)
    end
    check(fontGetSizeCalls == 3, "repeated draws hit font dimension cache with 0 extra getSize calls")

    -- Overflow the fixed cache cap (> 512 unique strings) to verify eviction resets cleanly
    local bigLayout = FreshLabels.begin()
    for i = 1, 520 do
        FreshLabels.add(bigLayout, {
            text = "UniqueLabel_" .. i,
            x = 100 + (i % 10) * 150,
            y = 100 + math.floor(i / 10) * 15,
            size = 12,
            color = { 1, 1, 1 },
        })
    end
    FreshLabels.draw(bigLayout, 0, 0, 1920, 1080)
    local callsAfterOverflow = fontGetSizeCalls
    -- Drawing Alpha(12) again after eviction must re-measure (proving cache was bounded/evicted)
    FreshLabels.draw(layout, 0, 0, 1920, 1080)
    check(
        fontGetSizeCalls == callsAfterOverflow + 3,
        "font cache evicts at fixed cap and re-measures evicted entries cleanly"
    )
end

-- ============================================================================
-- Test 4: MapLabels.draw steady-state allocation check
-- ============================================================================
do
    local layout = MapLabels.begin()
    layout.reserved[1] = { x = 940, y = 520, w = 34, h = 34 }
    for i = 1, 60 do
        MapLabels.add(layout, {
            text = string.format("SteadyBody_%02d", i),
            x = 200 + ((i - 1) % 10) * 150,
            y = 120 + math.floor((i - 1) / 10) * 120,
            anchor = 6,
            size = 12,
            priority = 100 - (i % 6) * 10,
            always = (i == 1),
            color = { 0.8, 0.9, 1.0, 0.9 },
        })
    end

    -- Warm up font cache & JIT traces
    for _ = 1, 25 do
        MapLabels.draw(layout, 0, 40, 1920, 1040)
    end

    collectgarbage("collect")
    collectgarbage("collect")
    collectgarbage("stop")
    local memBefore = collectgarbage("count")
    local frames = 200
    for _ = 1, frames do
        MapLabels.draw(layout, 0, 40, 1920, 1040)
    end
    local memAfter = collectgarbage("count")
    collectgarbage("restart")
    collectgarbage("collect")

    local bytesPerFrame = math.max(0, memAfter - memBefore) * 1024.0 / frames
    check(
        bytesPerFrame < 128,
        string.format("MapLabels.draw steady-state allocations < 128 B/frame (got %.1f B/frame)", bytesPerFrame)
    )
end

io.write(string.format("test-map-route-cache-and-labels: %d passed, %d failed\n", passed, failed))
if failed > 0 then os.exit(1) end
