---@type UIPage
local LoadingGame = UICore.Page {
    name = "Loading_Game"
}

---@type ResponsiveSize
local ResponsiveSize = require("Types.ResponsiveSize")
local SaveGame = require("Core.Save.SaveGame")
local GalaxyMap = require("UI.GalaxyMap")
local GalaxyGraph = require("Shared.Galaxy.GalaxyGraph")
local DrawEx = require("UI.DrawEx")

-- The screen while a save loads (`LimitTheoryRedux:loadGame`) or a new game is generated
-- (`LimitTheoryRedux:newGame`). Behind it, the game's galaxy fills the screen as the galaxy testbed
-- draws it (each cluster in its own colour), turning slowly; drag it to turn and tilt it. The
-- player's system is ringed and, in a save, each system its history left held is ringed in its
-- faction's colour (as the history's timelapse colours them). Over it, the save's name, where and how long it was played, and how far the load
-- is. The world is built over frames, so this screen keeps drawing, and the galaxy keeps turning,
-- the whole time.

local SPACE = Color(0.018, 0.024, 0.042, 1.0)
-- How opaque a held system's faction ring is.
local HELD_ALPHA = 0.6
-- Radians a second the galaxy turns on its own, and radians a dragged pixel turns or tilts it.
local TURN = 0.06
local DRAG = 0.008

---The load (or new game) under way, or nil.
---@return SaveJob|nil
local function job()
    return SaveGame.loading
end

---What the backdrop draws, from a save that was read: its galaxy, the player's system, and who
---holds each system at the end of its history. Nil without a galaxy.
---@param save LoadedSave
---@return table|nil
function LoadingGame.backdropOf(save)
    local galaxy = save.sections.galaxy
    if not galaxy or rawtype(galaxy.data) ~= "table" then return nil end
    local ok, graph = pcall(GalaxyGraph.fromData, galaxy.data)
    if not ok then return nil end
    local game = save.sections.game and save.sections.game.data or {}
    local history = save.sections.history and save.sections.history.data
    local owners = {}
    local systems = history and history.model and history.model.systems
    for i, s in ipairs(rawtype(systems) == "table" and systems or {}) do owners[s.id or i] = s.owner end
    return LoadingGame.backdropOfGalaxy(graph, game.galaxySystem or graph.start, owners)
end

---What the backdrop draws for a galaxy: the player's system ringed, each system in the colour of
---the faction in `owners` (system id -> faction), the rest unheld.
---@param graph GalaxyGraph
---@param system integer|nil
---@param owners table<integer, integer>|nil
---@return table
function LoadingGame.backdropOfGalaxy(graph, system, owners)
    return { map = GalaxyMap(graph), system = system or graph.start, owners = owners or {}, yaw = 0.6,
        tilt = math.rad(40), last = Engine:getTime() }
end

---Draws the backdrop of the load under way (immediate mode, under the page's own widgets).
---@param w number
---@param h number
function LoadingGame.drawBackdrop(w, h)
    DrawEx.SimpleRect(0, 0, w, h, SPACE)
    local j = job()
    local backdrop = j and j.backdrop
    if not backdrop then return end
    local factionColor = require("UI.HistoryTimelapse").factionColor
    local now = Engine:getTime()
    local dt = math.min(now - backdrop.last, 0.1)
    backdrop.last = now
    -- Dragging turns and tilts it; else it turns on its own.
    local mouse = Input:mouse()
    local p = mouse:position()
    if mouse:isDown(MouseControl.Left) then
        local drag = backdrop.drag
        if drag then
            backdrop.yaw = backdrop.yaw + (p.x - drag.x) * DRAG
            backdrop.tilt = math.max(0, math.min(math.pi / 2, backdrop.tilt + (p.y - drag.y) * DRAG))
        end
        backdrop.drag = { x = p.x, y = p.y }
    else
        backdrop.drag = nil
        backdrop.yaw = backdrop.yaw + dt * TURN
    end
    local owners = backdrop.owners
    -- The testbed's dots are sized for a window about 720 pixels high.
    local dotScale = math.max(1, h / 720)
    backdrop.map:draw(w * 0.03, h * 0.01, w * 0.94, h * 0.84, {
        yaw = backdrop.yaw,
        tilt = backdrop.tilt,
        tiltFlat = true,
        fixedFit = true,
        points = "small",
        size = function() return dotScale end,
        highlight = backdrop.system,
        ring = next(owners) and function(s)
            local owner = owners[s.id]
            if not owner or owner == 0 then return nil, 0, 0, 0 end
            local r, g, b = factionColor(owner)
            return r, g, b, HELD_ALPHA
        end or nil,
    })
end

function LoadingGame:onInput() end
function LoadingGame:onUpdate(dt) end
function LoadingGame:onPageOpen()
    GameState:SetState(Enums.GameStates.LoadingScreen)
end
function LoadingGame:onPageClose() end

local function percent()
    local j = job()
    return j and math.floor(j.fraction * 100 + 0.5) or 0
end

local function playTime(seconds)
    seconds = math.floor(seconds or 0)
    return format("%d:%02d played", math.floor(seconds / 3600), math.floor(seconds / 60) % 60)
end

LoadingGame:addContent(UIComponent.Container {
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Bottom },
    layoutType = GuiLayoutType.Vertical,
    padding = { 0, 70 },
    contents = {
        UIComponent.Text {
            text = function()
                local j = job()
                return j and j.title or "LOADING"
            end,
            font = "Unageo-Medium",
            size = 15,
            color = Color(0.51, 0.92, 1.0, 0.9),
        },
        UIComponent.Text {
            text = function()
                local j = job()
                return j and j.name or ""
            end,
            font = "Unageo-Semibold",
            size = 40,
            color = Color(0.94, 0.96, 1.0, 1.0),
            outline = true,
        },
        UIComponent.Text {
            text = function()
                local j = job()
                local info = j and j.info
                if not info then return "" end
                local parts = {}
                if info.system then parts[#parts + 1] = info.system end
                if info.playTime then parts[#parts + 1] = playTime(info.playTime) end
                if info.credits then parts[#parts + 1] = format("%d credits", math.floor(info.credits)) end
                return table.concat(parts, "   ·   ")
            end,
            font = "Unageo-Regular",
            size = 18,
            color = Color(0.72, 0.78, 0.88, 1.0),
        },
        UIComponent.ProgressBar {
            size = ResponsiveSize(640, 6, true),
            margin = { 0, 22 },
            padding = { 0, 0 },
            align = { AlignHorizontal.Center, AlignVertical.Center },
            minValue = 0,
            maxValue = 100,
            currentValue = percent,
            borderWidth = 0,
            borderColor = Color(0, 0, 0, 0),
            -- No figure inside so thin a bar: the line under it says how far the load is.
            color = {
                text = Color(0, 0, 0, 0),
                background = Color(0.51, 0.92, 1.0, 1.0),
                highlight = Color(0.51, 0.92, 1.0, 1.0),
            },
        },
        UIComponent.Text {
            text = function()
                local j = job()
                return j and format("%s   %d%%", j.label, percent()) or ""
            end,
            font = "Unageo-Regular",
            size = 16,
            color = Color(0.82, 0.86, 0.94, 1.0),
        },
    },
})

return LoadingGame
