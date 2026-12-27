local DrawEx = require("UI.DrawEx")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ScreenProjection = require("Shared.Helpers.ScreenProjection")
local QueryKinds = require("Shared.Query.QueryKinds")
local MapStyle = require("Modules.Map.MapStyle")
local NameComponent = require("Modules.Core.Components.NameComponent")
local RaidSystem = require("Modules.Factions.Systems.RaidSystem")
local RadioSystem = require("Modules.Comms.Systems.RadioSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local MissionManager = require("Modules.Missions.Managers.MissionManager")
local MissionHud = require("Modules.Missions.Managers.MissionHud")
local MissionSystem = require("Modules.Missions.Systems.MissionSystem")
local PlayerFaction = require("Modules.Player.Managers.PlayerFaction")
local PanelNews = require("Modules.UI.PanelNews")
local EntityName = require("Shared.Helpers.EntityName")

-- Design: doc/script/missions.md

---Draws the missions over the flight view and the map, immediately (Imm), in the docked screens'
---style (`MapStyle`): a violet mark where the tracked mission's step points (a diamond with its name
---and distance, a flag on the screen's edge when it is off the screen, a dashed ring round an area
---to search), the tracker at the top right (the mission, its step, how far the step is, the steps
---still hidden), and a card for each notice the mission system gives. The tracker and the cards are
---boxes in the holo blue, the end's card gold; violet is left to the mark and the step that points at
---it. The marks go through any world-to-screen mapping, so the map draws them too.
---@class MissionRenderSystem
local MissionRenderSystem = Class("MissionRenderSystem", function(self)
    ---@type MissionNotice|nil The card on the screen
    self.card = nil
    self.cardAt = 0
    self.news = PanelNews()
end)

local C, F = MapStyle.Color, MapStyle.Font

local DIAMOND_HALF = 8
local EDGE_MARGIN = 36
local RING_SEGMENTS = 72
local MAX_CALLS = 2
-- Seconds a card stays, by its notice's kind, and its fades.
local CARD_SECONDS = { new = 5, step = 3, ["end"] = 5, charter = 5, independence = 5, levy = 3, war = 5, wanted = 6 }
local FADE_IN, FADE_OUT = 0.25, 0.6
-- A longer text goes on over more lines, up to these; past them it ends in "…", so that a box never grows over
-- the view. Each line past a text's first keeps its card for longer.
local CARD_TITLE_LINES, CARD_TEXT_LINES, LINE_SECONDS = 2, 4, 1.5
local TRACKER_TITLE_LINES, TRACKER_STEP_LINES = 2, 3

-- The eyebrow of an end card, by the mission's outcome.
local OUTCOMES = {
    complete = "MISSION COMPLETE", failed = "MISSION FAILED", dropped = "MISSION DROPPED",
    skipped = "TUTORIAL SKIPPED", closed = "CONTRACT CLOSED", cold = "THE TRAIL WENT COLD", lapsed = "OFFER LAPSED",
    lifted = "ORDER LIFTED",
}

local SOURCES = { tutorial = "TUTORIAL", lead = "LEAD", contract = "CONTRACT", discovery = "EXPLORATION",
    orders = "ORDERS" }

---The eyebrow of a mission of `source`.
---@param source string
---@return string
function MissionRenderSystem.sourceName(source)
    return SOURCES[source] or (source or ""):upper()
end

---What an ended mission's outcome reads as.
---@param outcome string
---@return string
function MissionRenderSystem.outcomeName(outcome)
    return OUTCOMES[outcome] or ("MISSION " .. tostring(outcome):upper())
end

local function playerPosition()
    local ship = PlayerManager:getShip()
    return ship and QueryKinds.positionOf(ship) or nil
end

-- Marks ----------------------------------------------------------------------------------------------

local function diamond(x, y, h, color)
    DrawEx.SimpleTri(x, y - h, x + h, y, x, y + h, color)
    DrawEx.SimpleTri(x, y - h, x, y + h, x - h, y, color)
end

local function diamondOutline(x, y, h, color)
    DrawEx.SimpleLine(x, y - h, x + h, y, color, 1)
    DrawEx.SimpleLine(x + h, y, x, y + h, color, 1)
    DrawEx.SimpleLine(x, y + h, x - h, y, color, 1)
    DrawEx.SimpleLine(x - h, y, x, y - h, color, 1)
end

-- One position reused for the ring's points.
local ringPoint
---A dashed ring of `radius` game units round `centre`, flat in the system's plane.
local function dashedRing(toScreen, ctx, centre, radius, alpha)
    ringPoint = ringPoint or Position(0, 0, 0)
    local px, py
    for i = 0, RING_SEGMENTS do
        local a = i / RING_SEGMENTS * 2 * math.pi
        ringPoint.x, ringPoint.y, ringPoint.z =
            centre.x + radius * math.cos(a), centre.y, centre.z + radius * math.sin(a)
        local x, y = toScreen(ctx, ringPoint)
        if x and px and i % 2 == 1 then DrawEx.SimpleLine(px, py, x, y, MapStyle.color(C.Mission, alpha), 1) end
        px, py = x, y
    end
end

---A mark's label: its name, and its distance from the player's ship under it; right of the mark, or
---left of it near the window's right edge.
local function label(x, y, text, distance, alpha, color)
    local k = MapStyle.scale
    local w, gap = 320 * k, (DIAMOND_HALF + 6) * k
    local left = x + gap + w > Window:width()
    local lx, ax = left and (x - gap - w) or (x + gap), left and 1 or 0
    MapStyle.text(text, 12, lx, y - 15 * k, w, 16 * k, color, alpha, F.Semibold, ax)
    if distance then MapStyle.text(distance, 11, lx, y + 1 * k, w, 14 * k, C.Ink2, alpha, F.Number, ax) end
end

---Draws a step's mark through `toScreen(ctx, pos)` (a pixel, or nil when it can't be shown). In the
---flight view `projector` puts a mark off the screen on its edge; on the map a hidden mark is left out.
---@param mark MissionMark|{ position: Position, color: Color|nil }
---@param text string
---@param toScreen fun(ctx: any, pos: Position): number|nil, number|nil
---@param ctx any
---@param alpha number|nil
---@param projector ScreenProjector|nil
function MissionRenderSystem:drawMark(mark, text, toScreen, ctx, alpha, projector)
    local pos = mark.position
    if not pos then return end
    alpha = alpha or 1
    local color = mark.color or C.Mission
    local here = playerPosition()
    local distance = here and UniverseScaleConfig:formatDistance(here:distance(pos)) or nil
    if mark.radius then dashedRing(toScreen, ctx, pos, mark.radius, 0.7 * alpha) end
    local x, y = toScreen(ctx, pos)
    local onScreen = x and (not projector or ScreenProjection.inViewport(projector, x, y, -EDGE_MARGIN))
    local k = MapStyle.scale
    if onScreen then
        local h = DIAMOND_HALF * k
        diamond(x, y, h * 0.5, MapStyle.color(color, alpha))
        diamondOutline(x, y, h, MapStyle.color(color, 0.9 * alpha))
        label(x, y, mark.radius and ("Search  " .. text) or text, distance, alpha, color)
    elseif projector then
        local ex, ey, angle = ScreenProjection.edgeOf(projector, pos, EDGE_MARGIN * k)
        local h = DIAMOND_HALF * k
        local cx, cy = math.cos(angle), math.sin(angle)
        -- A flag pointing out of the screen, the mark's distance beside it.
        DrawEx.SimpleTri(ex + cx * h * 1.6, ey + cy * h * 1.6, ex - cy * h, ey + cx * h, ex + cy * h, ey - cx * h,
            MapStyle.color(color, 0.9 * alpha))
        local tx = ex - cx * 30 * k - 60 * k
        local ty = ey - cy * 22 * k - 8 * k
        MapStyle.text(distance or text, 11, tx, ty, 120 * k, 16 * k, color, alpha, F.Number, 0.5)
    end
end

---Draws the tracked mission's mark in the flight view, through the active camera's projector.
---@param projector ScreenProjector
function MissionRenderSystem:drawFlight(projector)
    local mission = MissionSystem:tracked()
    local line = mission and MissionHud.lineOf(mission)
    if not (line and line.mark) then return end
    MapStyle.setWindow(projector.w, projector.h)
    self:drawMark(line.mark, line.label or "", ScreenProjection.toScreen, projector, 1, projector)
end

---Draws a mark on the ships that called for help from a raider and that the player hears (`RaidSystem`,
---`RadioSystem`), the nearest `MAX_CALLS`, in the flight view.
---@param projector ScreenProjector
function MissionRenderSystem:drawCalls(projector)
    if not next(RaidSystem.raids) then return end
    local here, calls = playerPosition(), {}
    if not here then return end
    for _, raid in pairs(RaidSystem.raids) do
        if RadioSystem:hears(raid.victim, "distress") then
            local at = QueryKinds.positionOf(raid.victim)
            calls[#calls + 1] = { ship = raid.victim, at = at, d = here:distance(at) }
        end
    end
    table.sort(calls, function(a, b)
        if a.d ~= b.d then return a.d < b.d end
        return a.ship.id < b.ship.id
    end)
    MapStyle.setWindow(projector.w, projector.h)
    for i = 1, math.min(#calls, MAX_CALLS) do
        local name = EntityName.within(calls[i].ship, "a ship")
        self:drawMark({ position = calls[i].at, color = C.Warn }, "Raid on " .. name,
            ScreenProjection.toScreen, projector, 1, projector)
    end
end

---Draws every active mission's mark through `toScreen(ctx, pos)` (the map), the tracked one brighter.
---@param toScreen fun(ctx: any, pos: Position): number|nil, number|nil
---@param ctx any
---@param alpha number|nil
function MissionRenderSystem:drawMarks(toScreen, ctx, alpha)
    local tracked = MissionSystem:tracked()
    for _, mission in ipairs(MissionManager:active()) do
        local line = MissionHud.lineOf(mission)
        if line and line.mark then
            local bright = tracked ~= nil and tracked.id == mission.id
            self:drawMark(line.mark, line.label or "", toScreen, ctx, (alpha or 1) * (bright and 1 or 0.45))
        end
    end
end

-- The tracker ------------------------------------------------------------------------------------------

-- The tracker's texts as they were broken into lines last, by their place.
local trackerLines = {}

---`MapStyle.wrap` of the tracker's text at `place`, broken again only when it or its room is another.
---@return string[] lines To read only
local function trackerWrap(place, text, face, size, w, max)
    local kept = trackerLines[place]
    if not kept or kept.text ~= text or kept.w ~= w or kept.scale ~= MapStyle.scale then
        kept = { text = text, w = w, scale = MapStyle.scale, lines = MapStyle.wrap(text, face, size, w, max) }
        trackerLines[place] = kept
    end
    return kept.lines
end

---Draws the tracked mission at the top right of a `w` x `h` screen while it has news (`PanelNews`: another
---mission, step or count of them, a bar that moved on), always for a tutorial or with `hold`. Returns how
---far down it takes the screen in design pixels (`MapStyle.scale`), nil while it doesn't show, and its box in
---window pixels.
---@param w number
---@param h number
---@param hold boolean|nil
---@return number|nil bottom
---@return number|nil x
---@return number|nil y
---@return number|nil width
---@return number|nil height
function MissionRenderSystem:drawTracker(w, h, hold)
    local mission = MissionSystem:tracked()
    local line = mission and MissionHud.lineOf(mission)
    if not line then
        self.news:clear()
        return
    end
    local says = table.concat({ line.title, line.step or "", line.done, line.shown, line.hidden,
        math.floor((line.progress or 0) * 20) }, "|")
    local alpha = self.news:update(says, hold or line.source == "tutorial")
    if alpha <= 0 then return end
    MapStyle.setWindow(w, h)
    local k = MapStyle.scale
    local tw = math.floor(360 * k)
    local x, y = w - tw - math.floor(24 * k), math.floor(96 * k)
    local ix, iw = x + 16 * k, tw - 30 * k
    local title = trackerWrap("title", line.title, F.Semibold, 16, iw, TRACKER_TITLE_LINES)
    local step = line.step and trackerWrap("step", line.step, F.Medium, 13, iw - 14 * k, TRACKER_STEP_LINES) or {}
    local more = (math.max(0, #title - 1) * 20 + math.max(0, #step - 1) * 18) * k
    local th = 92 * k + more + (line.progress and 10 * k or 0) + (line.hidden > 0 and 18 * k or 0)
    MapStyle.panel(x, y, tw, th, 0.85 * alpha)
    DrawEx.SimpleRect(x + 1, y + 14 * k, 2, th - 28 * k, MapStyle.color(C.Holo, alpha))
    MapStyle.text("MISSION  ·  " .. MissionRenderSystem.sourceName(line.source), 10, ix, y + 8 * k, iw, 14 * k,
        C.Holo, alpha, F.Semibold)
    -- The step being done of all of them, the hidden ones counted (the tracker tells how many there are).
    local total = line.shown + line.hidden
    MapStyle.text(string.format("%d / %d", math.min(line.done + 1, total), total), 10, ix, y + 8 * k, iw,
        14 * k, C.Ink3, alpha, F.Number, 1)
    MapStyle.lines(title, 16, ix, y + 25 * k, iw, 20 * k, C.Ink, alpha, F.Semibold)
    local ly = y + (50 + math.max(0, #title - 1) * 20) * k
    if line.step then
        diamond(ix + 4 * k, ly + 9 * k, 4 * k, MapStyle.color(C.Mission, alpha))
        MapStyle.lines(step, 13, ix + 14 * k, ly, iw - 14 * k, 18 * k, C.Ink2, alpha, F.Medium)
        ly = ly + math.max(0, #step - 1) * 18 * k
        local here = playerPosition()
        if line.mark and line.mark.position and here then
            MapStyle.text(UniverseScaleConfig:formatDistance(here:distance(line.mark.position)), 11, ix, ly + 18 * k,
                iw, 14 * k, C.Ink3, alpha, F.Number, 1)
        end
        ly = ly + 20 * k
    end
    if line.progress then
        ly = ly + 6 * k
        DrawEx.SimpleRect(ix, ly, iw * 0.7, 3 * k, MapStyle.color(C.HoloDim, alpha))
        DrawEx.SimpleRect(ix, ly, iw * 0.7 * line.progress, 3 * k, MapStyle.color(C.Holo, alpha))
        ly = ly + 4 * k
    end
    if line.hidden > 0 then
        MapStyle.text(string.format("+ %d step%s not yet known", line.hidden, line.hidden == 1 and "" or "s"), 11,
            ix, ly + 4 * k, iw, 16 * k, C.Ink3, alpha, F.Italic)
    end
    -- At the left: the step's distance ends at the right, in the line above or level with it.
    MapStyle.text("Y  MISSIONS", 10, ix, y + th - 20 * k, iw, 14 * k, C.Ink3, alpha, F.Number)
    -- What sits under it moves up as it goes.
    return (y + th * alpha) / k - 16 * (1 - alpha), x, y, tw, th
end

-- Cards ----------------------------------------------------------------------------------------------

---Draws the card of the notice on the screen, taking the next one when it is done: a mission's (none
---while the player is in a fight: the mission system holds them), else one of the player's faction
---(`PlayerFaction`, its own eyebrow). A card is in the holo blue, a completed mission's in gold. With
---`tell`, the card is not drawn: its heading is told there, once, with the step to do next.
---@param w number
---@param h number
---@param tell fun(text: string)|nil
function MissionRenderSystem:drawCards(w, h, tell)
    local now = Engine:getTime()
    local card = self.card
    if card and now - self.cardAt > (card.seconds or CARD_SECONDS[card.kind] or 4) then card = nil end
    if not card then
        card = MissionSystem:nextNotice() or PlayerFaction:nextNotice()
        self.cardAt = now
    end
    self.card = card
    if not card then return end
    MapStyle.setWindow(w, h)
    local k = MapStyle.scale
    local cw = math.floor(480 * k)
    if card.scale ~= k then
        card.scale = k
        card.titleLines = MapStyle.wrap(card.title, F.Semibold, 18, cw - 32 * k, CARD_TITLE_LINES)
        card.lines = MapStyle.wrap(card.kind ~= "end" and card.text or "", F.Regular, 13, cw - 32 * k, CARD_TEXT_LINES)
        card.seconds = (CARD_SECONDS[card.kind] or 4) + math.max(0, #card.lines - 1) * LINE_SECONDS
    end
    local age = now - self.cardAt
    local alpha = math.max(0, math.min(1, age / FADE_IN, (card.seconds - age) / FADE_OUT))
    local done = card.kind == "end" and card.outcome == "complete"
    local accent = done and C.Gold or C.Holo
    local eyebrow = card.eyebrow or card.kind == "new" and "NEW MISSION" or card.kind == "step" and "STEP DONE"
        or MissionRenderSystem.outcomeName(card.outcome)
    if tell then
        if not card.told then
            card.told = true
            local line = card.kind ~= "end" and card.mission and MissionHud.lineOf(card.mission)
            tell(eyebrow .. ": " .. card.title .. (line and line.step and ". Next: " .. line.step or ""))
        end
        return
    end
    local titleH = 24 + math.max(0, #card.titleLines - 1) * 22
    local ch = (#card.lines > 0 and titleH + 42 + #card.lines * 18 or titleH + 38) * k
    local x, y = math.floor((w - cw) * 0.5), math.floor(110 * k)
    MapStyle.panel(x, y, cw, ch, 0.92 * alpha)
    if done then DrawEx.SimpleBorder(1, x, y, cw, ch, MapStyle.color(C.Gold, 0.8 * alpha)) end
    DrawEx.SimpleRect(x + 1, y + 1, cw - 2, 2 * k, MapStyle.color(accent, alpha))
    MapStyle.text(eyebrow, 11, x, y + 10 * k, cw, 14 * k, accent, alpha, F.Semibold, 0.5)
    MapStyle.lines(card.titleLines, 18, x, y + 27 * k, cw, 22 * k, done and C.Gold or C.Ink, alpha, F.Semibold, 0.5)
    MapStyle.lines(card.lines, 13, x + 16 * k, y + (31 + titleH) * k, cw - 32 * k, 18 * k, C.Ink2, alpha,
        F.Regular, 0.5)
end

---Forgets the card on the screen (the game ended).
function MissionRenderSystem:clear()
    self.card = nil
    self.news:clear()
end

return MissionRenderSystem()
