--[[----------------------------------------------------------------------------
  bench-map-render: repeatable headless LuaJIT benchmark measuring frame time
  and Lua GC allocation delta for:
    1. GalaxyMap hover preview (drawInfo), drawContextMenu, and MapLabels.draw
       on a 26-system Large galaxy.
    2. SystemMap dense star system label layout (MapLabels.draw with ~60
       celestial/station/fleet labels + reserved player marker).

  Usage (from the repository root):
      luajit tools/bench-map-render.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]bench%-map%-render%.lua$")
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

---@class (exact) BenchFontHandle
---@field getSize fun(self: BenchFontHandle, s: string): { x: number, y: number, z: number, w: number }

local fontGetSizeCalls = 0
---@type table<string, BenchFontHandle>
local fontCache = {}
HeadlessEnv.setGlobal("Cache", {
    ---@param name string
    ---@param size number
    ---@return BenchFontHandle
    Font = function(name, size)
        local key = name .. ":" .. tostring(size)
        local handle = fontCache[key]
        if not handle then
            ---@type BenchFontHandle
            handle = {
                ---@param _ BenchFontHandle
                ---@param s string
                ---@return { x: number, y: number, z: number, w: number }
                getSize = function(_, s)
                    fontGetSizeCalls = fontGetSizeCalls + 1
                    -- Match typical font glyph bounding box allocation
                    return { x = 0, y = 0, z = #s * size * 0.6, w = size * 1.1 }
                end,
            }
            fontCache[key] = handle
        end
        return handle
    end,
})

HeadlessEnv.setGlobal("Meridian", {
    canDriveJump = function() return false end,
    course = nil,
    setCourse = noop,
})

-- Preload UI and game module stubs needed by GalaxyMap & MapLabels
HeadlessEnv.setPreload("UI.DrawEx", function()
    return {
        TextAlpha = noop,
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
        ---@param right number
        ---@param _y number
        ---@param _h number
        ---@return number, number
        sidePanel = function(right, _y, _h) return right - 320, 300 end,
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

--- Build a deterministic 26-system Large galaxy with realistic gate connectivity.
---@param count integer
---@return Galaxy
local function buildGalaxy(count)
    ---@type GalaxySystem[]
    local systems = {}
    ---@type GalaxyLink[]
    local links = {}
    local linkId = 0

    for i = 1, count do
        local angle = (i - 1) * 2.399963229728653 -- golden angle
        local radius = 120 * math.sqrt(i)
        local pos = { x = math.cos(angle) * radius, y = 0, z = math.sin(angle) * radius }
        ---@cast pos Position
        systems[i] = {
            id = i,
            name = string.format("System %02d", i),
            seed = i,
            position = pos,
            links = {},
            hostility = ((i - 1) % 3) + 1,
        }
    end

    ---@param a integer
    ---@param b integer
    local function connect(a, b)
        for _, lid in ipairs(systems[a].links) do
            local existing = links[lid]
            if (existing.a == a and existing.b == b) or (existing.a == b and existing.b == a) then
                return
            end
        end
        linkId = linkId + 1
        local pa, pb = systems[a].position, systems[b].position
        local dx, dz = pb.x - pa.x, pb.z - pa.z
        links[linkId] = {
            id = linkId,
            a = a,
            b = b,
            distance = math.sqrt(dx * dx + dz * dz),
            inTree = true,
        }
        systems[a].links[#systems[a].links + 1] = linkId
        systems[b].links[#systems[b].links + 1] = linkId
    end

    -- Spanning chain + extra cross-links (average degree ~3-4)
    for i = 2, count do
        connect(i - 1, i)
        if i > 3 then connect(i - 3, i) end
        if i > 6 and i % 2 == 0 then connect(i - 6, i) end
    end

    ---@type Galaxy
    return { systems = systems, links = links, radius = 120 * math.sqrt(count) }
end

--- Build a reusable set of MapLabel descriptors for a map frame.
---@param count integer
---@param prefix string
---@return MapLabel[]
local function buildLabels(count, prefix)
    ---@type MapLabel[]
    local labels = {}
    for i = 1, count do
        local col = (i - 1) % 8
        local row = math.floor((i - 1) / 8)
        labels[i] = {
            text = string.format("%s %02d", prefix, i),
            x = 240 + col * 175 + ((i % 3) * 18),
            y = 140 + row * 105 + ((i % 2) * 14),
            anchor = 6 + (i % 5),
            size = (i % 4 == 0) and 11 or 10,
            priority = 100 - ((i - 1) % 10) * 10,
            always = (i == 1 or i == 7),
            color = { 0.85, 0.9, 0.95, 0.95 },
            order = i,
        }
    end
    return labels
end

--- Measure elapsed time and Lua GC allocation delta for `fn` over `frames`.
---@param name string
---@param frames integer
---@param fn fun()
local function measure(name, frames, fn)
    -- Warmup
    for _ = 1, 20 do fn() end

    collectgarbage("collect")
    collectgarbage("collect")
    collectgarbage("stop")

    local memBefore = collectgarbage("count")
    local t0 = os.clock()
    for _ = 1, frames do
        fn()
    end
    local dtMs = (os.clock() - t0) * 1000.0
    local memAfter = collectgarbage("count")

    collectgarbage("restart")
    collectgarbage("collect")

    local deltaKB = math.max(0, memAfter - memBefore)
    local bytesPerFrame = (deltaKB * 1024.0) / frames
    io.write(string.format(
        "%-36s | %6.2f ms total (%6.3f ms/frame) | %8.1f KB total (%7.1f B/frame)\n",
        name, dtMs, dtMs / frames, deltaKB, bytesPerFrame
    ))
end

local FRAMES = 600
local galaxy = buildGalaxy(26)
local gState = GalaxyMap:create()
GalaxyMap:open(gState, galaxy, 1, nil)
gState.hoveredId = 26
gState.contextMenu = { systemId = 26, x = 900, y = 500 }

local routeCalls = 0
local origRoute = GalaxyGenerator.route
---@param self GalaxyGenerator
---@param g Galaxy
---@param from integer
---@param to integer
---@return integer[]|nil
GalaxyGenerator.route = function(self, g, from, to)
    routeCalls = routeCalls + 1
    return origRoute(self, g, from, to)
end

local galaxyLabelSpecs = buildLabels(26, "System")
local systemLabelSpecs = buildLabels(60, "Station/Planet/Belt")

---@param specs MapLabel[]
---@return MapLabelLayout
local function makeLayout(specs)
    ---@type MapLabel[]
    local items = {}
    for i = 1, #specs do
        items[i] = specs[i]
    end
    return {
        items = items,
        reserved = { { x = 940, y = 520, w = 34, h = 34 } },
    }
end

-- Pre-build layouts so MapLabels.draw benchmark isolates draw() itself
local galaxyLayout = makeLayout(galaxyLabelSpecs)
local systemLayout = makeLayout(systemLabelSpecs)

io.write(string.format("=== Map Render Benchmark (%d frames, 26-system galaxy, 60-entity system) ===\n", FRAMES))

routeCalls = 0
fontGetSizeCalls = 0
measure("GalaxyMap: drawInfo + contextMenu", FRAMES, function()
    GalaxyMap:drawInfo(gState, 1920, 80)
    GalaxyMap:drawContextMenu(gState)
end)
local galaxyRouteCalls = routeCalls

fontGetSizeCalls = 0
measure("GalaxyMap: MapLabels.draw (26)", FRAMES, function()
    MapLabels.draw(galaxyLayout, 0, 40, 1920, 1040)
end)
local galaxyFontCalls = fontGetSizeCalls

fontGetSizeCalls = 0
measure("SystemMap: MapLabels.draw (60)", FRAMES, function()
    MapLabels.draw(systemLayout, 0, 40, 1920, 1040)
end)
local systemFontCalls = fontGetSizeCalls

io.write(string.format(
    "Counters (incl. 20 warmup frames): routeCalls=%d, galaxyFontGetSize=%d, systemFontGetSize=%d\n",
    galaxyRouteCalls, galaxyFontCalls, systemFontCalls
))
