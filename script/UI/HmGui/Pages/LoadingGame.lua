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
-- draws it (each cluster in its own colour), turning slowly; drag it to turn and tilt it. After a
-- moment the view moves in on the star system the game starts in (a save's: where its player is),
-- which pulses and is named. In a save, each system its history left held is ringed in its
-- faction's colour (as the history's timelapse colours them). Over it, the save's name, where and how long it was played, and how far the load
-- is. The world is built over frames, so this screen keeps drawing, and the galaxy keeps turning,
-- the whole time.

local SPACE = Color(0.018, 0.024, 0.042, 1.0)
-- How opaque a held system's faction ring is.
local HELD_ALPHA = 0.6
-- Radians a second the galaxy turns on its own, and radians a dragged pixel turns or tilts it.
local TURN = 0.06
local DRAG = 0.008
-- The move in on the start system: seconds before it starts, seconds it takes, how far it zooms.
local FOCUS_AFTER, FOCUS_SECONDS, FOCUS_ZOOM = 1.5, 5, 2.6
-- Seconds between the start system's pulses, and how many are on the way out at once.
local PULSE_EVERY, PULSES = 1.8, 3
local MARK = Color(0.51, 0.92, 1.0, 1.0)
local MARK_INK = Color(0.51, 0.92, 1.0, 1.0)
local NAME_INK = Color(0.94, 0.96, 1.0, 1.0)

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

---What the backdrop draws for a galaxy: the start system (`system`, the galaxy's start by default)
---moved in on and named, each system `owners` (system id -> faction) has ringed in its faction's
---colour. `caption` is written over the start system's name ("YOU START IN" for a new game).
---@param graph GalaxyGraph
---@param system integer|nil
---@param owners table<integer, integer>|nil
---@param caption string|nil
---@return table
function LoadingGame.backdropOfGalaxy(graph, system, owners, caption)
    system = system or graph.start
    local s = graph.systems[system]
    local now = Engine:getTime()
    return { map = GalaxyMap(graph), system = system, name = s and s.name, caption = caption,
        owners = owners or {}, yaw = 0.6, tilt = math.rad(40), last = now, started = now }
end

local function smooth(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

---The start system's pulses and name, where the map put it.
---@param backdrop table
---@param t number Seconds since the backdrop began
---@param scale number Pixels per design pixel
local function drawStart(backdrop, t, scale)
    local x, y = backdrop.map:screenOf(backdrop.system)
    if not x then return end
    -- Rings going out from it, fading as they grow.
    for i = 0, PULSES - 1 do
        local phase = ((t / PULSE_EVERY) + i / PULSES) % 1
        local r = (6 + 46 * phase) * scale
        MARK.a = 0.9 * (1 - phase) ^ 1.5
        local side = 2 * r + 40 * scale
        Imm.Shape(Shape.Ring, x - side / 2, y - side / 2, side, side, MARK, r, 0, 0, 0)
    end
    if not backdrop.name then return end
    -- A leader to its name, up and to the right.
    local fade = smooth((t - FOCUS_AFTER) / 1.2)
    if fade <= 0 then return end
    local lx, ly = x + 34 * scale, y - 34 * scale
    MARK_INK.a = 0.7 * fade
    Imm.Line(x + 7 * scale, y - 7 * scale, lx, ly, MARK_INK, 1.2 * scale)
    Imm.Line(lx, ly, lx + 26 * scale, ly, MARK_INK, 1.2 * scale)
    backdrop.captionFont = backdrop.captionFont or Cache.Font("Unageo-Medium", math.floor(12 * scale + 0.5))
    backdrop.nameFont = backdrop.nameFont or Cache.Font("Unageo-Semibold", math.floor(22 * scale + 0.5))
    local tx = lx + 32 * scale
    if backdrop.caption then
        MARK_INK.a = 0.9 * fade
        backdrop.captionFont:draw(backdrop.caption, tx, ly - 12 * scale, MARK_INK)
    end
    NAME_INK.a = fade
    backdrop.nameFont:draw(backdrop.name, tx, ly + 10 * scale, NAME_INK)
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
    local t = now - backdrop.started
    local focus = smooth((t - FOCUS_AFTER) / FOCUS_SECONDS)
    backdrop.map:draw(w * 0.03, h * 0.01, w * 0.94, h * 0.84, {
        yaw = backdrop.yaw,
        tilt = backdrop.tilt,
        tiltFlat = true,
        fixedFit = true,
        points = "small",
        size = function() return dotScale end,
        highlight = false,
        focus = backdrop.system,
        focusAmount = focus,
        zoom = 1 + (FOCUS_ZOOM - 1) * focus,
        ring = next(owners) and function(s)
            local owner = owners[s.id]
            if not owner or owner == 0 then return nil, 0, 0, 0 end
            local r, g, b = factionColor(owner)
            return r, g, b, HELD_ALPHA
        end or nil,
    })
    drawStart(backdrop, t, dotScale)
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
