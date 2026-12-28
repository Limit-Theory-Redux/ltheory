---@type UIPage
local LoadingGame = UICore.Page {
    name = "Loading_Game"
}

-- Its backdrop is its own: nothing dims it.
LoadingGame.noDarken = true

---@type ResponsiveSize
local ResponsiveSize = require("Types.ResponsiveSize")
local SaveGame = require("Core.Save.SaveGame")
local GalaxyMap = require("UI.GalaxyMap")
local GalaxyGraph = require("Shared.Galaxy.GalaxyGraph")
local DrawEx = require("UI.DrawEx")
local EnterScreen = require("UI.EnterScreen")

-- The screen while a save loads (`LimitTheoryRedux:loadGame`) or a new game is generated
-- (`LimitTheoryRedux:newGame`). Behind it, the game's galaxy fills the screen in the galaxy map's
-- look (haze, glowing dots, deep space), turning slowly; drag it to turn and tilt it. After a moment
-- the view moves in on the star system the game starts in (a save's: where its player is), which
-- pulses and is named on a plate placed clear of its neighbours. A new game's galaxy is coloured by
-- its clusters; a save's by the faction its history left holding each system (as the history's
-- timelapse colours them), its territories' links in their colours, with a legend of the factions in
-- view. Over it, the save's name (or a new galaxy's size and seed), where and how long it was
-- played, and how far the load is. A new game's history plays in the galaxy's place and ends on the
-- screen the player enters the game from (`EnterScreen`). The world is built over frames, so this screen keeps drawing,
-- and the galaxy keeps turning, the whole time.

---@param hex string "rrggbb"
---@param alpha number|nil
---@return Color
local function rgb(hex, alpha)
    return Color(tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255,
        tonumber(hex:sub(5, 6), 16) / 255, alpha or 1)
end

-- The palette and type of the game's docked station screens: deep-space ground, glass panels with a
-- cut top-left corner and a hairline border, a blue hologram accent; Unageo for words, Share Tech
-- Mono for numbers.
local UI = {
    Void = rgb("0a0e13"),
    Panel = rgb("111a23", 0.9),
    Line = Color(150 / 255, 180 / 255, 214 / 255, 0.24),
    Line2 = Color(176 / 255, 204 / 255, 236 / 255, 0.5),
    Ink = rgb("e3eaf2"),
    Ink2 = rgb("a2b1c3"),
    Ink3 = rgb("71819a"),
    Holo = rgb("4aa3ff"),
    Cyan = rgb("5fe3ff"),
}
local FONT = { Regular = "Unageo-Regular", Medium = "Unageo-Medium", Semibold = "Unageo-Semibold",
    Number = "ShareTechMono" }
-- The panels' cut corner, design pixels.
local CHAMFER = 15

local SPACE = UI.Void
-- Radians a second the galaxy turns on its own, and radians a dragged pixel turns or tilts it.
local TURN = 0.06
local DRAG = 0.008
-- The move in on the start system: seconds before it starts, seconds it takes, how far it zooms.
local FOCUS_AFTER, FOCUS_SECONDS, FOCUS_ZOOM, FOCUS_AMOUNT = 1.5, 7, 1.3, 0.6
-- Seconds between the start system's pulses, and how many are on the way out at once.
local PULSE_EVERY, PULSES = 1.8, 3
-- How far a pulse's glow reaches past its ring, in pixels at every window size (`ui/ring.glsl`).
local PULSE_GLOW = 75
local MARK = Color(UI.Cyan.r, UI.Cyan.g, UI.Cyan.b, 1)
local MARK_INK = Color(UI.Line2.r, UI.Line2.g, UI.Line2.b, 1)
local NAME_INK = Color(1, 1, 1, 1)
local NAME_TEXT = Color(UI.Ink.r, UI.Ink.g, UI.Ink.b, 1)
local CAPTION_TEXT = Color(UI.Holo.r, UI.Holo.g, UI.Holo.b, 1)
-- How opaque a link inside a faction's territory is; a held system's faction ring; the colour of a
-- system nobody holds, in a save.
local TERRITORY_ALPHA, HELD_RING_ALPHA = 0.9, 0.55
local UNHELD = { 0.45, 0.50, 0.62 }
local GLASS = Color(1, 1, 1, 1)
-- The legend's most factions.
local LEGEND_MOST = 6
local INK = Color(1, 1, 1, 1)
-- The labels' text outline and halo (as the page's own outlined text has them).
local OUTLINE = Color(0, 0, 0, 0.9)
local HALO = Color(0, 0, 0, 0.6)
-- The shade under the page's text, from this far down the screen to its bottom.
local SHADE_FROM, SHADE_STRIPS = 0.62, 32
local SHADE = Color(0, 0, 0, 0)

---The load (or new game) under way, or nil.
---@return SaveJob|nil
local function job()
    return SaveGame.loading
end

---How much of the page's own panel and text shows: they make way for a new game's last screen.
---@return number
local function shown()
    local j = job()
    return j and j.enter and j.enter:before() or 1
end

---`color` as far as the page's text shows.
---@param color Color
---@return fun(): Color
local function fading(color)
    local faded = Color(color.r, color.g, color.b, color.a)
    return function()
        faded.a = color.a * shown()
        return faded
    end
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
    local owners, names = {}, {}
    local model = history and history.model
    local systems = model and model.systems
    for i, s in ipairs(rawtype(systems) == "table" and systems or {}) do owners[s.id or i] = s.owner end
    if model and rawtype(model.factions) == "table" then
        for id, f in pairs(model.factions) do
            if rawtype(f) == "table" and f.name then names[f.id or id] = (tostring(f.name):gsub("^the ", "")) end
        end
    end
    local backdrop = LoadingGame.backdropOfGalaxy(graph, game.galaxySystem or graph.start, owners, "YOU ARE HERE")
    backdrop.factionNames = names
    return backdrop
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

---A glass panel in the docked screens' look, `fade` opaque: its fill, its hairline border, and its
---top-left corner cut off along a brighter edge.
---@param x number
---@param y number
---@param w number
---@param h number
---@param scale number Pixels per design pixel
---@param fade number|nil
local function glassPanel(x, y, w, h, scale, fade)
    fade = fade or 1
    local c = CHAMFER * scale
    local function paint(color, a) GLASS.r, GLASS.g, GLASS.b, GLASS.a = color.r, color.g, color.b, color.a * a; return GLASS end
    local fill = paint(UI.Panel, fade)
    DrawEx.SimpleRect(x + c, y, w - c, c, fill)
    DrawEx.SimpleRect(x, y + c, w, h - c, fill)
    DrawEx.SimpleTri(x, y + c, x + c, y, x + c, y + c, fill)
    local line = paint(UI.Line, fade)
    DrawEx.SimpleLine(x + c, y, x + w, y, line, 1)
    DrawEx.SimpleLine(x + w, y, x + w, y + h, line, 1)
    DrawEx.SimpleLine(x, y + h, x + w, y + h, line, 1)
    DrawEx.SimpleLine(x, y + c, x, y + h, line, 1)
    DrawEx.SimpleLine(x, y + c, x + c, y, paint(UI.Line2, fade), 1)
end

-- Where a label may go round its system: up-right, down-right, up-left, down-left.
local CORNERS = { { dx = 1, dy = -1 }, { dx = 1, dy = 1 }, { dx = -1, dy = -1 }, { dx = -1, dy = 1 } }

-- Seconds between two choices of the label's corner.
local PLACE_EVERY = 0.5

---The corner round (x, y) where a `w` x `h` label `gap` away covers the fewest systems and links.
---Chosen again every `PLACE_EVERY` seconds; the corner chosen stays until another covers clearly
---fewer, so the label doesn't jump as the galaxy turns.
local function placeLabel(backdrop, x, y, w, h, gap)
    local now = Engine:getTime()
    if backdrop.labelCorner and now < (backdrop.labelPlacedAt or 0) + PLACE_EVERY then
        return CORNERS[backdrop.labelCorner]
    end
    backdrop.labelPlacedAt = now
    local map = backdrop.map
    -- Where each system is on the screen, once for the four corners.
    local sx, sy = {}, {}
    for id = 1, #map.graph.systems do sx[id], sy[id] = map:screenOf(id) end
    local best, bestScore, scores = nil, math.huge, {}
    for i, c in ipairs(CORNERS) do
        local x0 = c.dx < 0 and x - gap - w or x + gap
        local y0 = c.dy < 0 and y - gap - h or y + gap
        local x1, y1 = x0 + w, y0 + h
        local score = 0
        local function inside(px, py) return px >= x0 and px <= x1 and py >= y0 and py <= y1 end
        for id = 1, #sx do
            if sx[id] and inside(sx[id], sy[id]) then score = score + 3 end
        end
        for _, link in ipairs(map.graph.links) do
            local ax, ay, bx, by = sx[link.a], sy[link.a], sx[link.b], sy[link.b]
            if ax and bx then
                for k = 1, 3 do
                    local f = k / 4
                    if inside(ax + (bx - ax) * f, ay + (by - ay) * f) then score = score + 1 end
                end
            end
        end
        scores[i] = score
        if score < bestScore then best, bestScore = i, score end
    end
    local kept = backdrop.labelCorner
    if not kept or scores[kept] > bestScore + 2 then backdrop.labelCorner = best end
    return CORNERS[backdrop.labelCorner]
end

---A legend of the factions holding systems on the screen, the largest first, top left.
local function drawLegend(backdrop, w, h, scale, factionColor)
    local map, counts = backdrop.map, {}
    for id, owner in pairs(backdrop.owners) do
        local x, y = map:screenOf(id)
        if owner ~= 0 and x and x >= 0 and x <= w and y >= 0 and y <= h then
            counts[owner] = (counts[owner] or 0) + 1
        end
    end
    local list = {}
    for owner, n in pairs(counts) do list[#list + 1] = { owner = owner, n = n } end
    if #list < 2 then return end
    table.sort(list, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.owner < b.owner end)
    backdrop.legendFont = backdrop.legendFont or Cache.Font(FONT.Regular, math.floor(14 * scale + 0.5))
    backdrop.legendHead = backdrop.legendHead or Cache.Font(FONT.Semibold, math.floor(13 * scale + 0.5))
    backdrop.legendNumber = backdrop.legendNumber or Cache.Font(FONT.Number, math.floor(14 * scale + 0.5))
    local names = backdrop.factionNames or {}
    local shown = math.min(#list, LEGEND_MOST)
    local texts, widest = {}, 0
    for i = 1, shown do
        texts[i] = names[list[i].owner] or format("Faction %d", list[i].owner)
        widest = math.max(widest, backdrop.legendFont:getSize2(texts[i]).x)
    end
    local pad, line, head = 18 * scale, 24 * scale, 40 * scale
    local px, py = 28 * scale, 28 * scale
    local pw = math.max(widest + 90 * scale, 200 * scale)
    local ph = head + shown * line + pad * 0.6
    glassPanel(px, py, pw, ph, scale)
    INK.r, INK.g, INK.b, INK.a = UI.Ink.r, UI.Ink.g, UI.Ink.b, 1
    backdrop.legendHead:draw("FACTIONS IN VIEW", px + pad, py + 26 * scale, INK)
    GLASS.r, GLASS.g, GLASS.b, GLASS.a = UI.Line.r, UI.Line.g, UI.Line.b, UI.Line.a
    DrawEx.SimpleLine(px, py + head - 4 * scale, px + pw, py + head - 4 * scale, GLASS, 1)
    for i = 1, shown do
        local e = list[i]
        local cy = py + head + (i - 1) * line
        local r, g, b = factionColor(e.owner)
        INK.r, INK.g, INK.b, INK.a = r, g, b, 1
        DrawEx.SimpleRect(px + pad, cy + 7 * scale, 8 * scale, 8 * scale, INK)
        INK.r, INK.g, INK.b, INK.a = UI.Ink2.r, UI.Ink2.g, UI.Ink2.b, 1
        backdrop.legendFont:draw(texts[i], px + pad + 18 * scale, cy + 16 * scale, INK)
        local count = tostring(e.n)
        local cw = backdrop.legendNumber:getSize2(count).x
        INK.r, INK.g, INK.b, INK.a = UI.Ink3.r, UI.Ink3.g, UI.Ink3.b, 1
        backdrop.legendNumber:draw(count, px + pw - pad - cw, cy + 16 * scale, INK)
    end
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
        local r = (5 + 40 * phase) * scale
        MARK.a = (1 - phase) ^ 1.5
        local side = 2 * (r + PULSE_GLOW)
        Imm.Shape(Shape.RingGlow, x - side / 2, y - side / 2, side, side, MARK, r, 0, 0, 0)
    end
    -- The system itself, a bright point in the pulses' middle.
    MARK.a = 1
    DrawEx.PointGlow(x, y, 14 * scale, MARK)
    DrawEx.Circle(x, y, 2.5 * scale, NAME_INK)
    if not backdrop.name then return end
    local fade = smooth((t - FOCUS_AFTER) / 1.2)
    if fade <= 0 then return end
    backdrop.captionFont = backdrop.captionFont or Cache.Font(FONT.Semibold, math.floor(12 * scale + 0.5))
    backdrop.nameFont = backdrop.nameFont or Cache.Font(FONT.Semibold, math.floor(24 * scale + 0.5))
    local nameSize = backdrop.nameFont:getSize2(backdrop.name)
    local captionSize = backdrop.caption and backdrop.captionFont:getSize2(backdrop.caption)
    local pad = 14 * scale
    local bw = math.max(nameSize.x, captionSize and captionSize.x or 0) + 2 * pad
    local bh = nameSize.y + (captionSize and captionSize.y + 4 * scale or 0) + 2 * pad
    local gap = 40 * scale
    local corner = placeLabel(backdrop, x, y, bw, bh, gap)
    local bx = corner.dx < 0 and x - gap - bw or x + gap
    local by = corner.dy < 0 and y - gap - bh or y + gap
    -- A leader from the system to the plate's nearer corner.
    local cx, cy = corner.dx < 0 and bx + bw or bx, corner.dy < 0 and by + bh or by
    if corner.dx > 0 and corner.dy > 0 then
        -- The plate's top-left corner is cut off: to the cut's middle.
        cx, cy = bx + CHAMFER * scale * 0.5, by + CHAMFER * scale * 0.5
    end
    MARK_INK.a = 0.7 * fade
    Imm.Line(x + corner.dx * 8 * scale, y + corner.dy * 8 * scale, cx, cy, MARK_INK, 1.2 * scale)
    glassPanel(bx, by, bw, bh, scale, fade)
    local tx, ty = bx + pad, by + pad
    if captionSize then
        CAPTION_TEXT.a = fade
        backdrop.captionFont:drawOutlined(backdrop.caption, tx, ty + captionSize.y, CAPTION_TEXT, OUTLINE, HALO)
        ty = ty + captionSize.y + 4 * scale
    end
    NAME_TEXT.a = fade
    backdrop.nameFont:drawOutlined(backdrop.name, tx, ty + nameSize.y * 0.8, NAME_TEXT, OUTLINE, HALO)
end

---The glass panel the page's text sits on (as the page lays it out: the bar 40% of the width, the
---text in a block 70 pixels over the bottom).
local function drawTextPanel(w, h)
    glassPanel(w * 0.28, h - 250, w * 0.44, 206, 1, shown())
end

---A shade under the page's text, so it reads over the galaxy.
local function drawShade(w, h)
    local top = h * SHADE_FROM
    local strip = (h - top) / SHADE_STRIPS
    for i = 0, SHADE_STRIPS - 1 do
        SHADE.a = 0.82 * smooth((i + 0.5) / SHADE_STRIPS) * shown()
        DrawEx.SimpleRect(0, top + i * strip, w, strip + 1, SHADE)
    end
end

---A new game's history playing as it is made (`HistoryTimelapse`), in place of the still galaxy: it
---turns and takes its clicks and keys. Once it reaches the present, played or skipped, the last screen
---(`EnterScreen`) goes on from there.
local function drawTimelapse(j, timelapse, w, h)
    local now = Engine:getTime()
    local dt = math.min(now - (timelapse.drawnAt or now), 0.1)
    timelapse.drawnAt = now
    local enter = j.enter
    if not enter then
        timelapse:handleInput()
        j.hint = timelapse:hintText()
    elseif timelapse:pressed() then
        enter:press()
    end
    timelapse:update(dt)
    if not enter and timelapse:atPresent() then
        enter = EnterScreen(timelapse, j.backdrop and j.backdrop.system or timelapse.graph.start, j.unattended)
        j.enter = enter
    end
    if enter then
        enter:update(dt, j.ready == true)
        enter:drawGalaxy(w, h)
        drawStart({ map = timelapse.map, system = enter.system }, enter.age, math.max(1, h / 720))
    else
        timelapse:draw(0, 0, w, h, { hint = false })
    end
    if shown() > 0 then
        drawShade(w, h)
        drawTextPanel(w, h)
        DrawEx.PushAlpha(shown())
        timelapse:drawHint(0, 0, w, h, j.hint)
        DrawEx.PopAlpha()
    end
    if enter then enter:drawStory(w, h, j.label, j.fraction) end
end

---Draws the backdrop of the load under way (immediate mode, under the page's own widgets).
---@param w number
---@param h number
function LoadingGame.drawBackdrop(w, h)
    DrawEx.SimpleRect(0, 0, w, h, SPACE)
    local j = job()
    if j and j.timelapse then return drawTimelapse(j, j.timelapse, w, h) end
    local backdrop = j and j.backdrop
    if not backdrop then
        drawTextPanel(w, h)
        return
    end
    local factionColor = require("UI.HistoryTimelapse").factionColor
    local now = Engine:getTime()
    local dt = math.min(now - backdrop.last, 0.1)
    backdrop.last = now
    -- Dragging turns and tilts it (a drag begun on this screen); else it turns on its own.
    local mouse = Input:mouse()
    local p = mouse:position()
    if Input:isPressed(Button.MouseLeft) then backdrop.drag = { x = p.x, y = p.y } end
    if backdrop.drag and mouse:isDown(MouseControl.Left) then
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
    local factions = next(owners) ~= nil
    -- The testbed's dots are sized for a window about 720 pixels high.
    local dotScale = math.max(1, h / 720)
    local t = now - backdrop.started
    local focus = smooth((t - FOCUS_AFTER) / FOCUS_SECONDS)
    backdrop.map:draw(0, 0, w, h * 0.9, {
        yaw = backdrop.yaw,
        tilt = backdrop.tilt,
        tiltFlat = true,
        fixedFit = true,
        points = "small",
        size = function() return dotScale end,
        glow = true,
        haze = true,
        backdrop = true,
        tintLinks = not factions,
        highlight = false,
        focus = backdrop.system,
        focusAmount = FOCUS_AMOUNT * focus,
        zoom = 1 + (FOCUS_ZOOM - 1) * focus,
        -- A save's systems in their holders' colours, held ones ringed; its territories' links too.
        color = factions and function(s)
            local owner = owners[s.id]
            if owner and owner ~= 0 then return factionColor(owner) end
            return UNHELD[1], UNHELD[2], UNHELD[3]
        end or nil,
        ring = factions and function(s)
            local owner = owners[s.id]
            if not owner or owner == 0 then return nil, 0, 0, 0 end
            local r, g, b = factionColor(owner)
            return r, g, b, HELD_RING_ALPHA
        end or nil,
        linkColor = factions and function(link)
            local owner = owners[link.a]
            if not owner or owner == 0 or owners[link.b] ~= owner then return nil end
            local r, g, b = factionColor(owner)
            return r, g, b, TERRITORY_ALPHA
        end or nil,
    })
    drawStart(backdrop, t, dotScale)
    if factions then drawLegend(backdrop, w, h, dotScale, factionColor) end
    drawShade(w, h)
    drawTextPanel(w, h)
end

function LoadingGame:onInput() end
-- The frames the page was built in (it is built each frame it shows).
LoadingGame.updates = 0

function LoadingGame:onUpdate(dt)
    LoadingGame.updates = LoadingGame.updates + 1
end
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

---Line `i` of what happened to the player last, as the save tells it (`PlayerStory:lines`).
---@param i integer
---@return string
local function storyLine(i)
    local j = job()
    local story = j and j.info and j.info.story
    return type(story) == "table" and type(story[i]) == "string" and story[i] or ""
end

---@param i integer
local function storyText(i)
    return UIComponent.Text {
        visible = function() return storyLine(i) ~= "" end,
        text = function() return storyLine(i) end,
        font = FONT.Regular,
        size = 16,
        color = fading(i == 1 and UI.Ink or UI.Ink2),
    }
end

LoadingGame:addContent(UIComponent.Container {
    visible = function() return shown() > 0 end,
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
            font = FONT.Semibold,
            size = 14,
            color = fading(UI.Holo),
        },
        UIComponent.Text {
            text = function()
                local j = job()
                return j and j.name or ""
            end,
            font = FONT.Semibold,
            size = 38,
            color = fading(UI.Ink),
            outline = true,
            outlineColor = fading(Color(0, 0, 0, 1)),
            haloColor = fading(Color(0, 0, 0, 1)),
        },
        UIComponent.Text {
            text = function()
                local j = job()
                if j and j.subtitle then return j.subtitle end
                local info = j and j.info
                if not info then return "" end
                local parts = {}
                if info.system then parts[#parts + 1] = info.system end
                if info.playTime then parts[#parts + 1] = playTime(info.playTime) end
                if info.credits then parts[#parts + 1] = format("%d credits", math.floor(info.credits)) end
                return table.concat(parts, "   ·   ")
            end,
            font = FONT.Regular,
            size = 17,
            color = fading(UI.Ink2),
        },
        UIComponent.ProgressBar {
            -- The last screen has its own.
            visible = function() return shown() == 1 end,
            size = ResponsiveSize(640, 4, true),
            margin = { 0, 20 },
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
                background = UI.Holo,
                highlight = UI.Holo,
            },
        },
        UIComponent.Text {
            text = function()
                local j = job()
                return j and format("%s   %d%%", j.label, percent()) or ""
            end,
            font = FONT.Regular,
            size = 15,
            color = fading(UI.Ink2),
        },
        storyText(1),
        storyText(2),
        storyText(3),
    },
})

return LoadingGame
