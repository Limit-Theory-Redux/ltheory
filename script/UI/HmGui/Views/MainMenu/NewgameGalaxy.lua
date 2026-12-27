-- New Game's galaxy step (for a galaxy scenario): the galaxy's and its history's settings, and a live 3D preview of the
-- galaxy the game will generate from the Universe Seed and these settings, regenerated as they change,
-- over frames (a `FrameScheduler` task), the last preview shown meanwhile. The preview is a galaxy map (`UI/GalaxyMap`): systems as small glowing
-- dots in their cluster's colour, the links between them, the galaxy's haze, deep space behind, the
-- map filling its box, seen from 60 degrees. Drag it to turn and tilt it; it turns slowly on its own.

---@type UIView
local NewgameGalaxyView = UICore.View {
    name = "NewgameGalaxy",
    noDarken = true -- the page darkens the scene itself
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")
local MenuRows = require("UI.HmGui.Components.MainMenu.Pages.MenuRows")
local GalaxySettings = require("Config.Gen.Rulesets.Galaxy.GalaxySettings")
local GalaxyGenerator = require("Shared.Galaxy.GalaxyGenerator")
local GalaxyMap = require("UI.GalaxyMap")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- The settings' column, and the preview's box in the rest of the page's panel, design pixels.
local LEFT_W, GAP, SUMMARY_H = 640, 20, 40
local PANEL = PageKit.PANEL
local BOX_X, BOX_Y = PANEL.x + LEFT_W + GAP, PANEL.y + GAP
local BOX_W = PANEL.w - LEFT_W - 2 * GAP
local BOX_H = PANEL.h - PageKit.FOOTER_H - 2 * GAP - SUMMARY_H

local VIEWS = { { name = "3D map", view = "map" }, { name = "Side", view = "side" },
    { name = "Topological", view = "topo" }, { name = "Clusters", view = "clusters" } }
local COLORS = { { name = "Clusters" }, { name = "Topology", fn = GalaxyMap.topologyColor },
    { name = "Habitability", fn = function(s) return 0.2 + 0.8 * s.habitability, 0.5 + 0.4 * s.habitability, 1 - 0.6 * s.habitability end } }

local preview = {
    key = nil,      -- the settings the last generation started from
    task = nil,     -- the generation under way (a `FrameTask`), at most one
    graph = nil,
    map = nil,
    ms = 0,
    view = 1,
    color = 1,
    yaw = 0.6,
    tilt = math.rad(60),
    drag = nil,     -- the mouse's last position while dragging
}

---The game's seed as New Game has it (the Universe Seed or the test seed).
local function gameSeed()
    local Newgame = require("UI.HmGui.Views.MainMenu.Newgame")
    return Newgame.currentSeed and Newgame.currentSeed() or 1
end

---The scenario New Game has picked.
local function scenario()
    local Newgame = require("UI.HmGui.Views.MainMenu.Newgame")
    return Newgame.currentScenario and Newgame.currentScenario()
end

---Generates the galaxy again when the seed or a setting changed.
local function refresh()
    local s = scenario()
    if not (s and s.galaxy) then return end
    local ruleset = s.galaxy
    local seed = GalaxySettings.galaxySeed(gameSeed())
    local g = GameState.gen.galaxy
    local key = table.concat({ tostring(seed), s.id or "", g.size, g.connection, g.clustering,
        tostring(g.stableWormholes), tostring(g.dimensions) }, "|")
    local task = preview.task
    if task and task:isDone() then
        -- Shown only when the settings are still the ones it was made from.
        preview.task = nil
        local made = task:getResult()
        if not made then
            Log.Warn("New Game: the galaxy preview failed: %s", tostring(task:getError()))
        elseif made.key == key then
            preview.graph, preview.map, preview.ms = made.graph, made.map, made.ms
        end
    end
    -- One generation at a time: settings changed while it runs start the next when it is done.
    if key ~= preview.key and not preview.task then
        preview.key = key
        local settings = GalaxySettings.apply(ruleset, g)
        preview.task = FrameScheduler:spawn("galaxy-preview", function()
            local clock = TimeStamp.Now()
            local graph = GalaxyGenerator.generate(settings, seed)
            FrameScheduler:checkpoint()
            return { key = key, graph = graph, map = GalaxyMap(graph), ms = clock:getElapsed() * 1000 }
        end)
    end
end

---The preview box in window pixels.
local function box()
    local ctx = PageKit.context()
    local s = ctx.s
    return (ctx.ox + BOX_X) * s, (ctx.oy + BOX_Y) * s, BOX_W * s, BOX_H * s
end

---Draws the preview (after the menu, as an overlay).
local function drawPreview()
    if not preview.map then return end
    local x, y, w, h = box()
    local view = VIEWS[preview.view].view
    preview.map:draw(x, y, w, h, {
        backdrop = true, haze = true, glow = true, tintLinks = true,
        view = view, color = COLORS[preview.color].fn,
        points = "small", yaw = preview.yaw, tilt = preview.tilt,
        tiltFlat = true,
        -- The topological layout doesn't turn.
        fixedFit = view ~= "topo",
    })
    Imm.Border(1, x, y, w, h, Style.Color.Line)
end

---The names of a galaxy setting's choices, as `label` writes them.
local function settingNames(list, label)
    local names = {}
    for i, entry in ipairs(list) do names[i] = label(entry) end
    return names
end

---The index of the galaxy setting's current choice.
local function settingIndex(list, key)
    for i, entry in ipairs(list) do
        if entry.name == GameState.gen.galaxy[key] then return i end
    end
    return 1
end

local function names(list)
    local out = {}
    for i, e in ipairs(list) do out[i] = e.name end
    return out
end

---Whether the game runs a history: without an economy it has none.
local function hasHistory()
    return (GameState.gen.economyDensity or 0) > 0
end

local list = MenuRows("menu-galaxy")

function NewgameGalaxyView:onInput() end

---@param data EventData|number The frame's event data (or its seconds)
function NewgameGalaxyView:onUpdate(data)
    local dt = type(data) == "number" and data or (data and data:deltaTime()) or 0
    refresh()
    if preview.map and VIEWS[preview.view].view == "topo" then
        -- Fewer iterations a frame the more systems there are (an iteration costs about its system count).
        preview.map:topology():run(math.min(20, math.max(1, math.floor(2000 / #preview.graph.systems))))
    end
    -- Dragging in the box turns the galaxy; else it turns slowly on its own.
    local mouse = Input:mouse()
    local p = mouse:position()
    local x, y, w, h = box()
    if mouse:isDown(MouseControl.Left) then
        if preview.drag then
            preview.yaw = preview.yaw + (p.x - preview.drag.x) * 0.008
            -- From straight above to edge-on.
            preview.tilt = math.max(0, math.min(math.pi / 2, preview.tilt + (p.y - preview.drag.y) * 0.008))
            preview.drag = { x = p.x, y = p.y }
        elseif p.x >= x and p.x <= x + w and p.y >= y and p.y <= y + h then
            preview.drag = { x = p.x, y = p.y }
        end
    else
        preview.drag = nil
        preview.yaw = preview.yaw + dt * 0.12
    end
end

function NewgameGalaxyView:onViewOpen(isPageOpen)
    preview.key = nil
    refresh()
    PageKit.opened()
    GameState.render.menuOverlay = drawPreview
end

function NewgameGalaxyView:onViewClose(isPageClose)
    if GameState.render.menuOverlay == drawPreview then GameState.render.menuOverlay = nil end
    list:close()
end

local function back()
    local Newgame = require("UI.HmGui.Views.MainMenu.Newgame")
    Newgame.keepSeed = true
    UIRouter:getCurrentPage():setView("Newgame")
end

local function start()
    local Newgame = require("UI.HmGui.Views.MainMenu.Newgame")
    if Newgame.start then Newgame.start() end
end

---A line about the previewed galaxy.
local function summaryText()
    local graph = preview.graph
    if not graph then return preview.task and "Generating the galaxy..." or "" end
    local s = graph:summary()
    return string.format("%s, %dD: %d systems, %d links, %d dead ends, %d clusters. Ready in %.0f ms.%s",
        graph.shape, graph.dims, s.systems, s.links, s.deadEnds, s.clusters, preview.ms,
        preview.task and " Generating the new one..." or "")
end

---@param key string a `GalaxySettings` choice of the galaxy
---@param from table[] its choices
---@return fun(): integer get, fun(index: integer) set
local function choiceOf(key, from)
    return function() return settingIndex(from, key) end,
        function(index) GameState.gen.galaxy[key] = from[index].name end
end

-- The stable wormholes a new galaxy can have.
local OFFERED = {}
for _, entry in ipairs(GalaxySettings.wormholes) do
    if not entry.old then OFFERED[#OFFERED + 1] = entry end
end

---@type MenuRow[]
local rows = {
    { kind = "section", label = "Galaxy" },
    {
        kind = "choice", label = "Size", help = "How many star systems the galaxy has.",
        options = settingNames(GalaxySettings.sizes, function(e)
            return e.min == e.max and e.name or string.format("%s (%d-%d)", e.name, e.min, e.max)
        end),
    },
    {
        kind = "choice", label = "Shape",
        help = "Flat (2D), or with height: systems above and below the plane, linked in 3D.",
        options = { "Flat (2D)", "With height (3D)" },
        get = function() return GameState.gen.galaxy.dimensions == 3 and 2 or 1 end,
        set = function(index) GameState.gen.galaxy.dimensions = index == 2 and 3 or 2 end,
    },
    {
        kind = "choice", label = "Links", help = "How many jump links the star systems have, and how many dead ends.",
        options = names(GalaxySettings.connections),
    },
    {
        kind = "choice", label = "Stable wormholes",
        help = "Natural ways between distant parts of the galaxy, there from the beginning and owned by no one.",
        options = names(OFFERED),
    },
    {
        kind = "choice", label = "Clustering",
        help = "How the galaxy groups into clusters: Low makes few large ones, High many small ones.",
        options = names(GalaxySettings.clusterings),
    },
    {
        kind = "choice", label = "Unstable wormholes",
        help = "Now and then a wormhole opens near you to a far system, and closes again within the hour.",
        options = { "On", "Off" },
        get = function() return GameState.gen.galaxy.unstableWormholes == false and 2 or 1 end,
        set = function(index) GameState.gen.galaxy.unstableWormholes = index == 1 end,
    },
    { kind = "section", label = "History", visible = hasHistory },
    {
        kind = "slider", label = "Years of history", visible = hasHistory,
        help = "How long civilizations grow before the game starts. A longer history takes longer to make.",
        min = 250, max = 5000, step = 250, default = Config.gen.historyYears,
        get = function() return GameState.gen.historyYears end,
        set = function(years) GameState.gen.historyYears = years end,
    },
    {
        kind = "slider", label = "Difficulty of spreading", visible = hasHistory,
        help = "How hard new systems are to settle: more leaves more of the galaxy empty, less settles more of it.",
        min = 50, max = 200, step = 10, default = math.floor(Config.gen.historySettleDifficulty * 100 + 0.5),
        format = function(percent) return string.format("%d %%", percent) end,
        get = function() return math.floor(GameState.gen.historySettleDifficulty * 100 + 0.5) end,
        set = function(percent) GameState.gen.historySettleDifficulty = percent / 100 end,
    },
    { kind = "section", label = "Preview" },
    {
        kind = "choice", label = "View", help = "How the preview shows the galaxy. Drag it to turn it.",
        options = names(VIEWS),
        get = function() return preview.view end,
        set = function(index) preview.view = index end,
    },
    {
        kind = "choice", label = "Colours", help = "What the preview's colours show.",
        options = names(COLORS),
        get = function() return preview.color end,
        set = function(index) preview.color = index end,
    },
}
rows[2].get, rows[2].set = choiceOf("size", GalaxySettings.sizes)
rows[4].get, rows[4].set = choiceOf("connection", GalaxySettings.connections)
rows[5].get, rows[5].set = choiceOf("stableWormholes", OFFERED)
rows[6].get, rows[6].set = choiceOf("clustering", GalaxySettings.clusterings)

-- The height the picked setting's help has under the settings.
local HELP_H = 220

NewgameGalaxyView:addContent(PageKit.page {
    title = "NEW GAME",
    back = back,
    header = function() require("UI.HmGui.Views.MainMenu.Newgame").steps(2) end,
    sideWidth = PANEL.w - 2 - LEFT_W,
    body = function(width, height, keys)
        Gui:beginVerticalContainer()
        Gui:setFixedHeight(height - HELP_H)
        Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
        list:draw(rows, keys)
        Gui:endContainer()
        Style.rule()
        list:help(width)
    end,
    -- (the preview is drawn over the box, `drawPreview`)
    side = function(_, height)
        Style.gap(nil, height - GAP / 2 - SUMMARY_H)
        Gui:beginStackContainer()
        Gui:setFixedHeight(SUMMARY_H)
        Style.text(summaryText(), 14, Style.Color.Ink3, Style.Font.Regular)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setMarginEx(GAP, 0, 0, 0)
        Gui:endContainer()
    end,
    hints = { { "Esc", "back" }, { { "↑", "↓" }, "pick" }, { { "←", "→" }, "change" }, { "Enter", "start" } },
    footer = function(keys)
        if PageKit.action("Game") then
            back()
            return
        end
        Style.fill()
        if PageKit.action("Start", Style.Button.Primary, "Enter") or keys.enter then start() end
    end,
})

NewgameGalaxyView.setPreviewView = function(index) preview.view = index end

return NewgameGalaxyView
