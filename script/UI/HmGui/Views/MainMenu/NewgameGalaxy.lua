-- New Game's galaxy step (for a galaxy scenario): the galaxy's settings, and a live 3D preview of the
-- galaxy the game will generate from the Universe Seed and these settings, regenerated as they change,
-- over frames (a `FrameScheduler` task), the last preview shown meanwhile. The preview is a galaxy map (`UI/GalaxyMap`): systems as small glowing
-- dots in their cluster's colour, the links between them, the galaxy's haze, deep space behind, the
-- map filling its box, seen from 60 degrees. Drag it to turn and tilt it; it turns slowly on its own.

---@type UIView
local NewgameGalaxyView = UICore.View {
    name = "NewgameGalaxy",
    noDarken = true -- the sidebar and the panel carry their own backgrounds
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local GalaxySettings = require("Config.Gen.Rulesets.Galaxy.GalaxySettings")
local GalaxyGenerator = require("Shared.Galaxy.GalaxyGenerator")
local GalaxyMap = require("UI.GalaxyMap")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

local FIELD_W = 340

-- The panel and the preview box in it, design pixels (the box relative to the panel).
local PANEL_X, PANEL_Y, PANEL_W, PANEL_H = 432, 52, 1508, 1018
local BOX_X, BOX_Y, BOX_W, BOX_H = 450, 40, 1018, 890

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
        tostring(g.wildLinks), tostring(g.dimensions) }, "|")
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
    local ctx = MenuStyle.context()
    local s = ctx.s
    return (ctx.ox + PANEL_X + BOX_X) * s, (ctx.oy + PANEL_Y + BOX_Y) * s, BOX_W * s, BOX_H * s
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
        -- A view that turns is fitted to the galaxy's bounding sphere, so its size holds as it turns, as
        -- the loading screen's does; the flat topological layout fits its own bounds.
        fixedFit = view ~= "topo",
    })
    Imm.Border(1, x, y, w, h, MenuStyle.color.fieldBorder)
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
    GameState.render.menuOverlay = drawPreview
end

function NewgameGalaxyView:onViewClose(isPageClose)
    if GameState.render.menuOverlay == drawPreview then GameState.render.menuOverlay = nil end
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

local LABEL_X, FIELD_X = 60, 60

NewgameGalaxyView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuLabel { x = 0, y = 88, w = MenuStyle.SIDEBAR_WIDTH, h = 70, size = 54, align = "center", text = "GALAXY", color = MenuStyle.color.text },
                UIComponent.MenuMainNav { selected = 1 },
                UIComponent.MenuButton { x = 17, y = 996, w = 140, h = 44, title = "Back", callback = back },
                UIComponent.MenuButton {
                    x = 178, y = 996, w = 140, h = 44, title = "Start", style = "go",
                    toolTip = "Starts the game in this galaxy.",
                    callback = start
                },
            }
        },
        UIComponent.MenuPanel {
            x = PANEL_X, y = PANEL_Y, w = PANEL_W, h = PANEL_H,
            contents = {
                UIComponent.MenuLabel { x = LABEL_X, y = 80, h = 40, text = "Size" },
                UIComponent.MenuDropdown {
                    x = FIELD_X, y = 126, w = FIELD_W,
                    toolTip = "How many star systems the galaxy has.",
                    selections = settingNames(GalaxySettings.sizes, function(e)
                        return e.min == e.max and e.name or string.format("%s (%d-%d)", e.name, e.min, e.max)
                    end),
                    getIndex = function() return settingIndex(GalaxySettings.sizes, "size") end,
                    setIndex = function(index) GameState.gen.galaxy.size = GalaxySettings.sizes[index].name end
                },
                UIComponent.MenuLabel { x = LABEL_X, y = 196, h = 40, text = "Shape" },
                UIComponent.MenuDropdown {
                    x = FIELD_X, y = 242, w = FIELD_W,
                    toolTip = "Flat (2D), or with height: systems above and below the plane, linked in 3D.",
                    selections = { "Flat (2D)", "With height (3D)" },
                    getIndex = function() return GameState.gen.galaxy.dimensions == 3 and 2 or 1 end,
                    setIndex = function(index) GameState.gen.galaxy.dimensions = index == 2 and 3 or 2 end
                },
                UIComponent.MenuLabel { x = LABEL_X, y = 312, h = 40, text = "Links" },
                UIComponent.MenuDropdown {
                    x = FIELD_X, y = 358, w = FIELD_W,
                    toolTip = "How many jump links the star systems have, and how many dead ends.",
                    selections = settingNames(GalaxySettings.connections, function(e) return e.name end),
                    getIndex = function() return settingIndex(GalaxySettings.connections, "connection") end,
                    setIndex = function(index) GameState.gen.galaxy.connection = GalaxySettings.connections[index].name end
                },
                UIComponent.MenuCheckbox {
                    x = FIELD_X, y = 414,
                    toolTip = "Rare long links between distant parts of the galaxy.",
                    get = function() return GameState.gen.galaxy.wildLinks end,
                    set = function(on) GameState.gen.galaxy.wildLinks = on end
                },
                UIComponent.MenuLabel { x = FIELD_X + 55, y = 414, h = 40, size = 22, font = "regular", text = "Wild links" },
                UIComponent.MenuLabel { x = LABEL_X, y = 484, h = 40, text = "Clustering" },
                UIComponent.MenuDropdown {
                    x = FIELD_X, y = 530, w = FIELD_W,
                    toolTip = "How the galaxy groups into clusters: Low makes few large ones, High many small ones.",
                    selections = settingNames(GalaxySettings.clusterings, function(e) return e.name end),
                    getIndex = function() return settingIndex(GalaxySettings.clusterings, "clustering") end,
                    setIndex = function(index) GameState.gen.galaxy.clustering = GalaxySettings.clusterings[index].name end
                },
                UIComponent.MenuLabel { x = LABEL_X, y = 640, h = 40, text = "Preview" },
                UIComponent.MenuDropdown {
                    x = FIELD_X, y = 686, w = FIELD_W,
                    toolTip = "How the preview shows the galaxy.",
                    selections = names(VIEWS),
                    getIndex = function() return preview.view end,
                    setIndex = function(index) preview.view = index end
                },
                UIComponent.MenuDropdown {
                    x = FIELD_X, y = 742, w = FIELD_W,
                    toolTip = "What the preview's colours show.",
                    selections = names(COLORS),
                    getIndex = function() return preview.color end,
                    setIndex = function(index) preview.color = index end
                },
                UIComponent.MenuLabel {
                    x = FIELD_X, y = 800, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                    text = "Drag the galaxy to turn it."
                },
                UIComponent.MenuLabel {
                    x = BOX_X, y = BOX_Y + BOX_H + 12, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                    text = summaryText
                },
            }
        },
    }
})

-- Shows the preview in the view at `index` of its view list (3D map, side, topological, clusters).
NewgameGalaxyView.setPreviewView = function(index) preview.view = index end

return NewgameGalaxyView
