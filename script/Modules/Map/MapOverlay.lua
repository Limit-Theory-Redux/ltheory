local DrawEx = require("UI.DrawEx")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructsComponents = require("Modules.Constructs.Components")
local SightsComponents = require("Modules.Sights.Components")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local RouteOverlayRenderSystem = require("Modules.UI.Systems.RouteOverlayRenderSystem")
local MapBattles = require("Modules.Map.MapBattles")
local MapStyle = require("Modules.Map.MapStyle")
local MapMissions = require("Modules.Map.MapMissions")
local MapAssets = require("Modules.Map.MapAssets")
local MapSystemInfo = require("Modules.Map.MapSystemInfo")
local MapOutliner = require("Modules.Map.MapOutliner")
local MapCommandCard = require("Modules.Map.MapCommandCard")
local MapBattleWindow = require("Modules.Map.MapBattleWindow")
local MapCloseMarks = require("Modules.Map.MapCloseMarks")
local MissionRenderSystem = require("Modules.UI.Systems.MissionRenderSystem")
local DiscoveryRenderSystem = require("Modules.UI.Systems.DiscoveryRenderSystem")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local ShipActions = require("Input.ActionBindings.ShipActions")
local GateEntrySystem = require("Modules.Travel.Systems.GateEntrySystem")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local AssetsRenderSystem = require("Modules.UI.Systems.AssetsRenderSystem")
local GameMenu = require("Modules.Map.GameMenu")
local ColonyInfo = require("Modules.Colonies.ColonyInfo")
local LegendLore = require("Modules.Discovery.Managers.LegendLore")
local MapScroll = require("Modules.Map.MapScroll")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local Emblems = require("UI.Emblems")

-- The text and controls over the map (doc/script/map.md): the labels of systems, bodies and
-- territories (laid out without overlaps when the map's `layoutNow` says so, drawn every frame at
-- their anchors), the reticles, the mode bar and the view buttons, the title, the selection's panel
-- (the system's overview, `MapSystemInfo`, while nothing is selected in the system), the legend with its search, the Missions panel and the missions' marks (`MapMissions`), and the
-- scale. It reads the map (`MapView`) it belongs to; it keeps only its own state: where labels went,
-- the label list, the legend's cache, the buttons, whether the Missions panel is open.

local MAX_GALAXY_LABELS = 45
-- Territory names drawn at most: the largest territories'.
local MAX_REGION_NAMES = 40
-- Space kept round a label, pixels (design).
local LABEL_PAD = 4
-- The label grid's cell, pixels: placed labels are kept by the cells they cover.
local LABEL_CELL = 96

---@class MapOverlay
---@field view MapView
local MapOverlay = Class("MapOverlay", function(self, view)
    self.view = view
    self.ui = { buttons = {} }
    -- Whether the Missions panel is open (`MapMissions`), and the Assets panel (`MapAssets`).
    self.missionsOpen = false
    self.assetsOpen = false
    -- On Command: the state of its list (`MapOutliner`), whether the system's overview shows in the card's place, and
    -- whether the line at the foot names every key.
    self.list = {}
    self.infoOpen = false
    self.keysOpen = false
    self.labels = { placed = {}, count = 0, grid = {}, frame = 0 }
end)

-- Overlay: labels, the reticles, the mode bar, the legend, the panel ---------------------------
-- In the docked screens' style (`MapStyle`): glass panels with a cut corner, capitals over a rule,
-- Unageo words and Share Tech Mono numbers, the blue hologram accent, cyan for the selection.

local C, F = MapStyle.Color, MapStyle.Font

---Whether the pointer is in a box.
---@return boolean
local function pointerIn(x, y, w, h)
    local mp = Input:mouse():position()
    return mp.x >= x and mp.x <= x + w and mp.y >= y and mp.y <= y + h
end

---Corner brackets round a point, turning slowly.
local function brackets(x, y, size, c, a, t)
    local len = math.max(4, size * 0.45)
    local ink = MapStyle.color(c, a)
    for k = 0, 3 do
        local ang = t * 0.6 + k * math.pi * 0.5 + math.pi * 0.25
        local ca, sa = math.cos(ang), math.sin(ang)
        local px, py = x + ca * size, y + sa * size
        local tx, ty = -sa, ca
        DrawEx.SimpleLine(px, py, px - ca * len * 0.7 + tx * len * 0.7, py - sa * len * 0.7 + ty * len * 0.7, ink, 1.5)
        DrawEx.SimpleLine(px, py, px - ca * len * 0.7 - tx * len * 0.7, py - sa * len * 0.7 - ty * len * 0.7, ink, 1.5)
    end
end

-- Text widths by face, size and text: labels repeat every frame.
local widths = {}

---A text's width in pixels at a design size.
local function widthOf(s, size, face)
    local px = math.floor(size * MapStyle.scale + 0.5)
    local key = (face or F.Medium) .. px
    local byText = widths[key]
    if not byText then
        byText = {}
        widths[key] = byText
    end
    local wv = byText[s]
    if not wv then
        wv = Cache.Font(face or F.Medium, px):getSize(s).z
        byText[s] = wv
    end
    return wv
end

---Whether a label's box (grown by LABEL_PAD) overlaps one placed already; places it if not. Placed
---boxes are kept in a grid of cells, so a frame's labels cost about linear time.
function MapOverlay:place(x, y, w, h)
    -- Between layouts the placed labels stand: nothing is placed again.
    if not self.layingOut then return true end
    local pad = LABEL_PAD * MapStyle.scale
    x, y, w, h = x - pad, y - pad, w + 2 * pad, h + 2 * pad
    local L = self.labels
    local grid = L.grid
    local c0, c1 = math.floor(x / LABEL_CELL), math.floor((x + w) / LABEL_CELL)
    local r0, r1 = math.floor(y / LABEL_CELL), math.floor((y + h) / LABEL_CELL)
    for cx = c0, c1 do
        for cy = r0, r1 do
            local cell = grid[cx * 4096 + cy]
            if cell and cell.frame == L.frame then
                for i = 1, cell.n do
                    local b = cell[i]
                    if x < b[1] + b[3] and x + w > b[1] and y < b[2] + b[4] and y + h > b[2] then return false end
                end
            end
        end
    end
    L.count = L.count + 1
    local b = L.placed[L.count] or {}
    b[1], b[2], b[3], b[4] = x, y, w, h
    L.placed[L.count] = b
    for cx = c0, c1 do
        for cy = r0, r1 do
            local key = cx * 4096 + cy
            local cell = grid[key]
            if not cell then
                cell = { n = 0 }
                grid[key] = cell
            end
            if cell.frame ~= L.frame then cell.frame, cell.n = L.frame, 0 end
            cell.n = cell.n + 1
            cell[cell.n] = b
        end
    end
    return true
end

---Keeps a label the layout placed: drawn every frame (`drawLabels`) at its anchor as projected then,
---with the same offset, so it moves with its point between layouts. `kind`: "system" (`ref` an id),
---"body" (an entry) or "region".
function MapOverlay:addLabel(kind, ref, text, size, ax, ay, lx, ly, w, h, color, alpha, face)
    local list = self.labelList
    local n = #list + 1
    local l = list[n] or {}
    l.kind, l.ref, l.text, l.size, l.dx, l.dy, l.w, l.h = kind, ref, text, size, lx - ax, ly - ay, w, h
    l.color, l.alpha, l.face = color, alpha, face
    l.tag, l.emblem = nil, nil
    list[n] = l
end

-- An exploration tag's colour, by its system's state (`Atlas:stateOf`).
local TAG_COLOR = { unvisited = C.Ink3, visited = C.Cyan, scanned = C.Cyan, surveyed = C.Gold }

---Gives the label just added an exploration tag after its text: "Unexplored", "Explored 64%"...
---@param system integer
---@param textW number The label text's width
function MapOverlay:tagLastLabel(system, textW)
    local tag = Atlas:tagOf(system)
    if not tag then return end
    local l = self.labelList[#self.labelList]
    local state, charted = Atlas:stateOf(system)
    l.tag, l.tagDx = tag, textW + 8 * MapStyle.scale
    l.tagColor = (state == "unvisited" and charted) and C.Warn or TAG_COLOR[state]
end

---Draws the labels of the last layout at their anchors' places this frame; behind the sweep between
---the Map and Command they type on.
function MapOverlay:drawLabels()
    local view = self.view
    local cam, plane, hs = view.camera, view.data.planeY or 0, view.heightScale
    local typed = view:chromeIn()
    for _, l in ipairs(self.labelList) do
        local x, y
        if l.kind == "system" then
            x, y = view:systemScreen(l.ref)
        elseif l.kind == "body" then
            local e = l.ref
            if e.mx then x, y = cam:project(e.mx, e.my, e.mz) end
        else
            local r = l.ref
            x, y = cam:project(r.x, plane + (r.y - plane) * hs, r.z)
        end
        l.x, l.y = x and x + l.dx, x and y + l.dy
        local alpha = l.alpha * view:farNameAlpha(l)
        if x and alpha > 0.004 then
            local text = l.text
            if typed < 1 then
                local n = math.floor(#text * typed + 0.5)
                text = n < #text and (text:sub(1, n) .. "_") or text
            end
            MapStyle.text(text, l.size, x + l.dx, y + l.dy, l.w, l.h, l.color, alpha, l.face)
            if l.emblem and typed >= 1 then
                local side = l.emblemSize
                Emblems.draw(view.data.model, view.data.graph, l.emblem, x - side * 0.5, y + l.emblemDy, side, alpha)
            end
            if l.tag and typed >= 1 then
                MapStyle.text(l.tag, l.size - 2, x + l.dx + l.tagDx, y + l.dy + 1, l.w, l.h, l.tagColor, alpha, F.Medium)
            end
        end
    end
end

---Whether the name of a body drawn by `drawLabels` this frame overlaps a box of the screen.
---@return boolean
function MapOverlay:bodyNameIn(x, y, w, h)
    for _, l in ipairs(self.labelList) do
        if l.kind == "body" and l.x and x < l.x + l.textW and x + w > l.x and y < l.y + l.h and y + h > l.y then
            return true
        end
    end
    return false
end

function MapOverlay:draw(w, h)
    local view = self.view
    MapStyle.setWindow(w, h)
    local k = MapStyle.scale
    -- Which labels show is laid out now and then (`prepare` decides); they are drawn every frame.
    local layout = view.layoutNow or not self.labelList
    self.layingOut = layout
    if layout then
        self.labels.count = 0
        self.labels.frame = (self.labels.frame or 0) + 1
        self.labelList = self.labelList or {}
        for i = #self.labelList, 1, -1 do self.labelList[i] = nil end
    end
    -- The cursor on something fixed, as last drawn: the plane doesn't show there.
    local mp = Input:mouse():position()
    local onControl = view:overControls(mp.x, mp.y) ~= nil
    self.ui.buttons = {}
    MapScroll.frame()
    -- On a tab of the game menu other than the map: its screen over the dimmed map, and the bar.
    if not GameMenu.onMap() then
        self.layingOut = false
        GameMenu.drawScreen(self, w, h)
        GameMenu.drawBar(self, w)
        return
    end
    local sysA = view.sysAlpha or 1
    -- Behind the sweep between the Map and Command, the panels slide in from the screen's sides.
    local slide = math.floor((1 - view:chromeIn()) ^ 2 * 220 * k)
    self.slideX = slide
    -- The fixed pieces take their space first, so the labels keep out of them; they are drawn over the map's marks.
    GameMenu.drawBar(self, w, true)
    local command = view.modeSet == "command"
    local railW = self:drawModeBar(w, true)
    self:drawTitle(true)
    local fw, fh = math.floor(300 * k), self:drawFlight(0, 0, 0, true)
    local fx, fy = w - fw - math.floor(24 * k) + slide, h - fh - math.floor(80 * k)
    local panelW = math.floor(320 * k)
    local px, py = w - panelW - math.floor(24 * k) + slide, math.floor(96 * k)
    -- The panel reaches down to the flight strip (or the scale) at most; its rows scroll past that.
    local room = (fh > 0 and fy or h - math.floor(70 * k)) - math.floor(16 * k) - py
    local lx, lb = math.floor(20 * k) - slide, h - math.floor(44 * k)
    local legendH = self:drawLegend(lx, lb, true)
    local listRight, listRoom = px + panelW, room
    if command then
        -- Command: its list has the panel's place, and the panel is the card at the left, over the legend.
        local listH = MapOutliner.draw(self, listRight, py, true, listRoom)
        local listW = MapOutliner.width()
        self:place(listRight - listW - 6 * k, py - 6 * k, listW + 12 * k, listH + 12 * k)
        px, room = lx, lb - legendH - math.floor(12 * k) - py
    end
    local drawPanel = command and MapCommandCard.draw or self.drawPanel
    -- What the player picks takes the place of the overview they opened.
    if self.infoFor ~= view.selected and not view.sameTarget(self.infoFor, view.selected) then self.infoOpen = false end
    if view.listPicked ~= self.infoPick then self.infoOpen = false end
    self.infoFor, self.infoPick = view.selected, view.listPicked
    local info = command and self.infoOpen and sysA > 0.5
    local panelH = info and 0 or drawPanel(self, px, py, panelW, true, room)
    -- Nothing selected in the system: the system's overview in the panel's place (on Command, when asked for).
    local overviewH = (panelH == 0 and sysA > 0.5 and (info or not command))
        and MapSystemInfo.draw(self, px, py, panelW, true, room) or 0
    if panelH > 0 or overviewH > 0 then
        self:place(px - 6 * k, py - 6 * k, panelW + 12 * k, math.max(panelH, overviewH) + 12 * k)
    end
    local mx, my, mw = math.floor(20 * k) + railW - slide, math.floor(96 * k), math.floor(380 * k)
    -- The system's layers, over the legend, while the system shows.
    local layersY = lb - legendH - math.floor((legendH > 0 and 40 or 30) * k)
    -- The Missions panel stops above them, with room for the Assets button under it.
    local missionsBottom = sysA > 0.3 and layersY or lb - legendH
    local missionsRoom = missionsBottom - my - math.floor(50 * k)
    local ay = my
    if not command then
        local missionsH = MapMissions.draw(self, mx, my, mw, true, false, missionsRoom)
        self:place(mx - 6 * k, my - 6 * k, mw + 12 * k, missionsH + 12 * k)
        ay = my + missionsH + math.floor(10 * k)
        local assetsH = MapAssets.draw(self, mx, ay, mw, true)
        self:place(mx - 6 * k, ay - 6 * k, mw + 12 * k, assetsH + 12 * k)
    end
    if fh > 0 then self:place(fx - 6 * k, fy - 6 * k, fw + 12 * k, fh + 12 * k) end
    if legendH > 0 then self:place(lx - 6 * k, lb - legendH - 6 * k, (command and 332 or 290) * k, legendH + 12 * k) end
    if sysA > 0.3 and not command then self:place(lx - 6 * k, layersY - 6 * k, 420 * k, 36 * k) end

    -- The player's system's chip keeps its space.
    if layout and view.here and view.data.count > 0 and sysA < 0.6 and view.screen.x[view.here] then
        self:place(view.screen.x[view.here] - 60 * k, view.screen.y[view.here] + 14 * k, 120 * k, 20 * k)
    end
    -- The territories' names under everything else.
    if layout then
        if sysA < 0.6 and view.regions then self:drawRegions(1 - sysA) end
        if sysA > 0.05 then self:drawBodyLabels(sysA) end
        if sysA < 0.8 and view.data.count > 0 then self:drawGalaxyLabels(1 - sysA) end
    end
    self.layingOut = false
    self:drawLabels()
    -- The autopilot's route, over the system.
    if view.routeOverlay and sysA > 0.3 and not view.away then
        RouteOverlayRenderSystem:draw(view.routeOverlay, view.worldToScreen, view)
    end
    -- The missions' marks, in the player's system.
    if sysA > 0.3 and not view.away then
        MissionRenderSystem:drawMarks(view.worldToScreen, view, sysA)
        DiscoveryRenderSystem:drawMarks(view.worldToScreen, view, sysA, view.isMarkSelected, view.isNamedAt)
    end
    self:drawReticles()
    self:drawPlane(onControl)
    GameMenu.drawBar(self, w)
    self:drawModeBar(w)
    self:drawTitle()
    if panelH > 0 then drawPanel(self, px, py, panelW, false, room) end
    if overviewH > 0 then MapSystemInfo.draw(self, px, py, panelW, false, room) end
    if legendH > 0 then self:drawLegend(lx, lb) end
    if command then
        MapOutliner.draw(self, listRight, py, false, listRoom)
    else
        if sysA > 0.3 then self:drawLayers(lx, layersY) end
        MapMissions.draw(self, mx, my, mw, false, false, missionsRoom)
        MapAssets.draw(self, mx, ay, mw)
    end
    if fh > 0 then self:drawFlight(fx, fy, fw) end
    self:drawScale(w, h)
    if command then MapBattleWindow.draw(self, w, h) end
    self:drawMenu(w, h)
    if command then
        MapOutliner.drawDrag(self)
        local bw, bh = math.floor(74 * k), math.floor(18 * k)
        local bx, by = math.floor(lx + slide + 332 * k), h - math.floor(44 * k) - bh
        MapStyle.button(bx, by, bw, bh, self.keysOpen and "FEWER KEYS" or "ALL KEYS", MapStyle.Button.Plain,
            pointerIn(bx, by, bw, bh), 10)
        self.ui.buttons[#self.ui.buttons + 1] = { x = bx, y = by, w = bw, h = bh,
            action = function() self.keysOpen = not self.keysOpen end }
        if not self.keysOpen then
            local hints = #PlayerFleet.selection.ids > 0
                and "Right click gives the order    Hold right click for more    Shift+scroll height    Drag ships onto a wing or a target    Esc stops"
                or "Click picks    Drag ships onto a wing or a target    Right click for more    Space next trouble    Esc stops"
            MapStyle.text(hints, 12, 0, h - 26 * k, w, 18 * k, C.Ink3, 0.9, F.Regular, 0.5)
            return
        end
    end
    local keys = command
        and "Click / Shift click / drag pick ships    1-0 wings    Ctrl+digit make wing    Shift+1-5 modes    Space next trouble"
        or "Click select    Double click fly    1-9 modes"
    MapStyle.text("Scroll zoom    Right drag turn    Right click menu    Middle drag / WASD pan    F focus    " .. keys .. "    Tab system / galaxy    Home galaxy    Q / E tabs    / search    X camera    R view"
        .. (view.pilot and string.format("    %s autopilot    %s travel drive", ControlsHelp.keysOf(GeneralActions.AutoPilotToggle),
            ControlsHelp.keysOf(ShipActions.TravelDrive)) or ""),
        12, 0, h - 26 * k, w, 18 * k, C.Ink3, 0.9, F.Regular, 0.5)
end

---Words of `text` in lines no wider than `w` pixels at `size` (an estimate from the size: the map's
---faces run about half their size a character).
---@return string[]
local function wrapText(text, size, w)
    local perLine = math.max(8, math.floor(w / (size * 0.52 * MapStyle.scale)))
    local lines, line = {}, ""
    for word in text:gmatch("%S+") do
        if line ~= "" and #line + 1 + #word > perLine then
            lines[#lines + 1] = line
            line = word
        else
            line = line == "" and word or (line .. " " .. word)
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    return lines
end

---The map's modes, a rail of buttons down the left side under the title (1-6 choose one), its
---hint under it; and the views and 2D or 3D at the top right. Returns the rail's width with its gap.
---With `measure` they only take their space from the labels.
---@param w number
---@param measure boolean|nil
---@return number
function MapOverlay:drawModeBar(w, measure)
    local view = self.view
    local k = MapStyle.scale
    local modes = view.modes
    local bw, bh, gap = math.floor(132 * k), math.floor(28 * k), math.floor(4 * k)
    local x0, y0 = math.floor(20 * k) - (self.slideX or 0), math.floor(96 * k)
    local mp = Input:mouse():position()
    -- The shown tab's accent: the Map's cyan, Command's amber.
    local accent, selected = GameMenu.accent(), GameMenu.selectedLook()
    -- Command's modes are in its legend.
    local rail = view.modeSet ~= "command"
    local railH = #modes * (bh + gap) - gap
    local mode = modes[view.mode]
    -- The hint under the rail, as wide as the rail where a panel opens beside it (the Assets panel).
    local hw = self.assetsOpen and bw or bw * 2.4
    local hint = rail and mode.hint and wrapText(mode.hint, 11, hw) or {}
    local top, topH = math.floor(18 * k), math.floor(32 * k)
    local vw, dw = math.floor(96 * k), math.floor(44 * k)
    local views, cams = view:views(), view.CAMERAS
    local vx = w - math.floor(24 * k) - #views * vw
    local dx0 = vx - math.floor(12 * k) - #cams * dw
    local railW = rail and bw + math.floor(14 * k) or 0
    if measure then
        if rail then self:place(x0 - 4, y0 - 22 * k, bw + 8, railH + (33 + 15 * math.max(1, #hint)) * k) end
        self:place(dx0 - 4, 10, vx - dx0 + #views * vw + 8, topH + 30 * k)
        return railW
    end
    if rail then MapStyle.text("MODE", 10, x0, y0 - 18 * k, bw, 16 * k, C.Ink3, 1, F.Semibold) end
    for i, m in ipairs(rail and modes or {}) do
        local y = y0 + (i - 1) * (bh + gap)
        local active = i == view.mode
        local over = mp.x >= x0 and mp.x <= x0 + bw and mp.y >= y and mp.y <= y + bh
        local look = active and selected or MapStyle.Button.Plain
        DrawEx.SimpleRect(x0, y, bw, bh, MapStyle.color(C.Void, 0.75))
        MapStyle.button(x0, y, bw, bh, m.name:upper(), look, over, 11)
        MapStyle.text(tostring(i), 11, x0 + 8 * k, y, 14 * k, bh, active and accent or C.Ink3, 1, F.Number)
        if active then DrawEx.SimpleRect(x0, y + 1, 2 * k, bh - 2, MapStyle.color(accent)) end
        self.ui.buttons[#self.ui.buttons + 1] = { x = x0, y = y, w = bw, h = bh, action = function() view:setMode(i) end }
    end
    for i, line in ipairs(hint) do
        MapStyle.text(line, 11, x0, y0 + railH + (6 + 15 * (i - 1)) * k, hw, 16 * k, C.Ink3, 1, F.Regular)
    end
    local y = top
    bh = topH
    -- The views, at the top right.
    for slot, i in ipairs(views) do
        local v = view.VIEWS[i]
        local x = vx + (slot - 1) * vw
        local active = i == view.view
        local over = mp.x >= x and mp.x <= x + vw and mp.y >= y and mp.y <= y + bh
        DrawEx.SimpleRect(x, y, vw, bh, MapStyle.color(C.Void, 0.75))
        MapStyle.button(x, y, vw, bh, v.name:upper(), active and selected or MapStyle.Button.Plain, over, 12)
        self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = y, w = vw, h = bh, action = function() view:setView(i) end }
    end
    MapStyle.text("R  VIEW", 10, vx, y + bh + 4 * k, #views * vw, 16 * k, C.Ink3, 1, F.Number, 1)
    -- The cameras (2D, 3D, tactical), left of the views.
    for i, mode in ipairs(cams) do
        local x = dx0 + (i - 1) * dw
        local active = mode == view.cameraMode
        local over = mp.x >= x and mp.x <= x + dw and mp.y >= y and mp.y <= y + bh
        DrawEx.SimpleRect(x, y, dw, bh, MapStyle.color(C.Void, 0.75))
        MapStyle.button(x, y, dw, bh, view.CAMERA_NAMES[mode], active and selected or MapStyle.Button.Plain, over, 12)
        self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = y, w = dw, h = bh, action = function() view:setCameraMode(mode) end }
    end
    MapStyle.text("X", 10, dx0, y + bh + 4 * k, #cams * dw, 16 * k, C.Ink3, 1, F.Number, 1)
    return railW
end

---The name of what the map shows, at the top left. With `measure` it only takes its space from the labels.
---@param measure boolean|nil
function MapOverlay:drawTitle(measure)
    local view = self.view
    local d, k = view.data, MapStyle.scale
    local sysA = view.sysAlpha or 1
    local shown = view:localSystem()
    local here = shown and d.names[shown]
    local title, note
    if sysA > 0.5 or d.count == 0 then
        title = here or "Star system"
        -- With discovery on: the system's things found of those the last scan counted.
        note = view:lastSeenText() or Knowledge:enabled() and (DiscoveryRenderSystem:countsText() or "System · not scanned yet (H in flight)")
            or string.format("System · %d bodies", #view.entries)
    else
        title = "Galaxy"
        note = string.format("%s · %d systems · %d links", d.graph.shape or "", d.count, #d.graph.links)
    end
    local x, y = math.floor(20 * k), math.floor(20 * k)
    local tw = math.max(widthOf(title:upper(), 18, F.Semibold), widthOf(note, 12, F.Regular)) + 44 * k
    -- On Command the system's overview opens here.
    local info = view.modeSet == "command" and sysA > 0.5
    if info then tw = math.max(320 * k, tw + 124 * k) end
    if measure then
        self:place(x - 4, y - 4, tw + 8, 64 * k)
        return
    end
    MapStyle.panel(x, y, tw, 56 * k, 0.85)
    DrawEx.SimpleRect(x + 1, y + 16 * k, 2, 28 * k, MapStyle.color(C.Holo))
    MapStyle.text(title:upper(), 18, x + 16 * k, y + 6 * k, tw, 26 * k, C.Ink, 1, F.Semibold)
    MapStyle.text(note, 12, x + 16 * k, y + 30 * k, tw, 18 * k, C.Ink3, 1, F.Regular)
    if info then
        local bw, bh = math.floor(106 * k), math.floor(24 * k)
        local bx, by = x + tw - bw - 12 * k, y + 16 * k
        MapStyle.button(bx, by, bw, bh, "SYSTEM INFO", self.infoOpen and GameMenu.selectedLook() or MapStyle.Button.Plain,
            pointerIn(bx, by, bw, bh), 11)
        self.ui.buttons[#self.ui.buttons + 1] = { x = bx, y = by, w = bw, h = bh,
            action = function() self.infoOpen = not self.infoOpen end }
    end
end

function MapOverlay:drawGalaxyLabels(alpha)
    local view = self.view
    local d, sc = view.data, view.screen
    local order = view.labelOrder
    if not order then return end
    local k = MapStyle.scale
    local w, h = view.camera.w, view.camera.h
    local shown = 0
    local hov = view.hovered and view.hovered.system
    local sel = view.selected and view.selected.system
    local function label(i, strong)
        local x, y = sc.x[i], sc.y[i]
        if not x or x < -50 or x > w + 50 or y < -20 or y > h + 20 then return false end
        -- A system the player does not know is labelled only when hovered or selected: its distance.
        local known = d:known(i)
        if not known and not strong then return false end
        local dist = not known and d:distanceFromHere(i)
        local name = known and d.names[i] or (dist and string.format("Unknown star · %.1f ly", dist) or "Unknown star")
        local size = strong and 14 or 12
        local face = strong and F.Semibold or F.Medium
        local lw, lh = widthOf(name, size, face) + 4, (size + 4) * k
        local lx, ly = x + 15 * k, y - lh * 0.5
        -- The hovered and the selected system's tag, after its name: how far it is explored.
        local tagged = known and (i == hov or i == sel)
        local tagW = tagged and widthOf(Atlas:tagOf(i) or "", size - 2, F.Medium) + 8 * k or 0
        if not self:place(lx, ly, lw + tagW, lh) and not strong then return false end
        local depthA = Math.Clamp(1.25 - 0.3 * math.log(math.max(sc.d[i] / view.camera.dist, 1), 2), 0.35, 1)
        local p = (view.priority[i] or 1)
        local a = alpha * depthA * (strong and 1 or Math.Clamp(0.5 + p * 0.3, 0.5, 0.95))
        local c = (i == sel) and C.Cyan or (strong and C.Ink or C.Ink2)
        self:addLabel("system", i, name, size, x, y, lx, ly, lw + 40, lh, c, a, face)
        if tagged then self:tagLastLabel(i, lw) end
        return true
    end
    -- The selection, the hovered, the player's system first, then by priority.
    if sel then label(sel, true) end
    if hov and hov ~= sel then label(hov, true) end
    if view.here and view.here ~= sel and view.here ~= hov then label(view.here, true) end
    -- Tried at most a few times the labels shown: past that the screen is full.
    local tries = 0
    for _, i in ipairs(order) do
        if shown >= MAX_GALAXY_LABELS or tries >= MAX_GALAXY_LABELS * 5 then break end
        tries = tries + 1
        if i ~= sel and i ~= hov and i ~= view.here then
            if label(i, false) then shown = shown + 1 end
        end
    end
end

---How large an entry is drawn, pixels in radius.
local function markPx(view, e, depth)
    local least = e.kind == "asteroid" and view.rockMinPx(e.radius) or view.MIN_PX[e.kind] or 3
    return math.max(view.camera:pixels(e.radius * view.sysScale, depth), least)
end

local BODY_RANK = { star = 1, planet = 2, player = 2, station = 3, moon = 4, field = 4, rocks = 4, ship = 6,
    battle = 1, sight = 3 }
-- The kinds whose label tries every side of its mark before it is left out.
local BODY_LABEL = { star = true, planet = true, moon = true }

function MapOverlay:drawBodyLabels(alpha)
    local view = self.view
    local cam, k = view.camera, MapStyle.scale
    local sel = view.selected and view.selected.entry
    local hov = view.hovered and view.hovered.entry
    -- The player's ship, the selection, stars and planets first; moons and stations where there is
    -- room (a station with the count of the ships at it); another ship only when it is selected or
    -- under the cursor. "You" goes left of its mark, so the body the player is at keeps its name on
    -- the right.
    local order = self.bodyOrder or {}
    local n = 0
    for _, e in ipairs(view.entries) do
        local rank = BODY_RANK[e.kind] or 5
        -- The player's own ships are named like stations, where there is room.
        if e.own and e.kind == "ship" then rank = 3 end
        if e.kind == "player" or (sel and view.same(e.entity, sel.entity)) or (hov and view.same(e.entity, hov.entity)) then
            rank = 0
        end
        if e.kind ~= "ship" or rank <= 3 then
            n = n + 1
            local item = order[n] or {}
            item[1], item[2] = e, rank
            order[n] = item
        end
    end
    -- Of the rocks only the selected one and the one under the cursor are named.
    for i = 1, 2 do
        local e = i == 1 and sel or hov
        if e and e.kind == "asteroid" and not (i == 2 and sel and view.same(sel.entity, e.entity)) then
            n = n + 1
            local item = order[n] or {}
            item[1], item[2] = e, 0
            order[n] = item
        end
    end
    for i = n + 1, #order do order[i] = nil end
    self.bodyOrder = order
    table.sort(order, function(a, b)
        if a[2] ~= b[2] then return a[2] < b[2] end
        return a[1].entity.id < b[1].entity.id
    end)
    for _, item in ipairs(order) do
        local e, rank = item[1], item[2]
        if (e.shown or 1) > 0.25 and e.mx then
            local x, y, depth = cam:project(e.mx, e.my, e.mz)
            if x then
                local px = markPx(view, e, depth)
                -- Clear of the ring round a small selected rock.
                if e.kind == "asteroid" then px = math.max(px, math.min(px * 2.4, 28 * k)) end
                local size = rank <= 2 and 14 or 12
                local face = rank <= 1 and F.Semibold or F.Medium
                local text = e.markLabel or e.label
                local lw, lh = widthOf(text, size, face) + 4, (size + 4) * k
                local isSel = sel and view.same(e.entity, sel.entity)
                local left = e.kind == "player" and not isSel
                local lx, ly = left and (x - px - 6 * k - lw) or (x + px + 6 * k), y - lh * 0.5
                local placed = self:place(lx, ly, lw, lh) or rank == 0
                -- A body keeps its name where there is room on another side of its mark.
                if not placed and BODY_LABEL[e.kind] then
                    lx, ly = x - px - 6 * k - lw, y - lh * 0.5
                    placed = self:place(lx, ly, lw, lh)
                    if not placed then
                        lx, ly = x - lw * 0.5, y + px + 4 * k
                        placed = self:place(lx, ly, lw, lh)
                    end
                    if not placed then
                        ly = y - px - 4 * k - lh
                        placed = self:place(lx, ly, lw, lh)
                    end
                end
                if placed then
                    local c = isSel and C.Cyan or ((e.kind == "player" or e.own) and e.color)
                        or (view.modeSet == "command" and e.stance == "hostile" and C.DownInk) or (rank <= 2 and C.Ink or C.Ink2)
                    self:addLabel("body", e, text, size, x, y, lx, ly, lw + 40, lh, c, alpha * math.min(1, e.shown or 1), face)
                    self.labelList[#self.labelList].textW = lw
                end
            end
        end
    end
end

function MapOverlay:drawReticles()
    local view = self.view
    local cam, d, sc = view.camera, view.data, view.screen
    local t, k = view.time, MapStyle.scale
    local sysA = view.sysAlpha or 1
    -- The player's system on the galaxy map: a slow pulse.
    if view.here and d.count > 0 and sysA < 0.6 then
        local x, y = view:systemScreen(view.here)
        if x then
            local pulse = 0.5 + 0.5 * math.sin(t * 3)
            local a = (1 - sysA) * (0.55 + 0.35 * pulse)
            -- Its glow would turn white on the bright galaxy seen from afar.
            local far = view.farGalaxy
            DrawEx.Ring(x, y, (13 + 3 * pulse) * k, MapStyle.color(C.UpInk, a), not (far and far.picture > 0.5))
            -- On a dark chip, so it reads over whatever lies under it.
            local label = "YOU ARE HERE"
            local tw = widthOf(label, 11, F.Semibold) + 12 * k
            local cx, cy = x - tw * 0.5, y + 16 * k
            DrawEx.SimpleRect(cx, cy, tw, 17 * k, MapStyle.color(C.Void, 0.85 * (1 - sysA)))
            DrawEx.SimpleBorder(1, cx, cy, tw, 17 * k, MapStyle.color(C.UpInk, 0.6 * (1 - sysA)))
            MapStyle.text(label, 11, cx, cy, tw, 17 * k, C.UpInk, (1 - sysA) * 0.95, F.Semibold, 0.5)
        end
    end
    local function at(target)
        if not target then return nil end
        if target.system then
            if sysA > 0.6 then return nil end
            local x, y = view:systemScreen(target.system)
            if not x then return nil end
            return x, y, 11 * k
        end
        local e = target.entry
        if not e.mx or (view.bodyAlpha or 1) < 0.3 then return nil end
        local x, y, depth = cam:project(e.mx, e.my, e.mz)
        if not x then return nil end
        return x, y, markPx(view, e, depth) + 7 * k
    end
    local hx, hy, hs = at(view.hovered)
    if hx and not view.sameTarget(view.hovered, view.selected) then
        DrawEx.Ring(hx, hy, hs, MapStyle.color(C.Line2), false)
    end
    local sx, sy, ss = at(view.selected)
    if sx then brackets(sx, sy, ss + 4 * k, C.Cyan, 0.95, t) end
    MapCloseMarks.draw(view)
    -- The player's ships picked to take orders (`PlayerFleet`): a ring each, and the box being dragged. The close look
    -- marks them and their orders its own way.
    local picked, far = PlayerFleet.selection.ids, 1 - view:closeAlpha()
    if #picked > 0 and sysA > 0.3 and far > 0.01 then
        local ids = {}
        for _, id in ipairs(picked) do ids[id] = true end
        for _, e in ipairs(view.entries) do
            if e.own and e.kind == "ship" and e.entity and ids[e.entity.id] then
                local x, y, s = at({ entry = e })
                if x then
                    DrawEx.Ring(x, y, s + 2 * k, MapStyle.color(C.UpInk, 0.9 * far), false)
                    -- Under a direct order about something, or on its way to a point: a line there.
                    local place = PlayerFleet:headingFor(e.entity)
                    local target = not place and PlayerFleet:orderTarget(e.entity)
                    local entry = target and view:entryOf(target)
                    local tx, ty
                    if entry then tx, ty = at({ entry = entry }) end
                    if place then
                        tx, ty = cam:project(view:toMap(place))
                        if tx then DrawEx.Ring(tx, ty, 4 * k, MapStyle.color(C.UpInk, 0.7 * far), false) end
                    end
                    if tx then DrawEx.SimpleLine(x, y, tx, ty, MapStyle.color(C.UpInk, 0.45 * far), 1) end
                end
            end
        end
    end
    -- On Command: each battle's sides, and how the picked ships compare with what is pointed at.
    if view.modeSet == "command" and sysA > 0.3 then
        for _, e in ipairs(view.entries) do
            if e.kind == "battle" then
                local x, y, s = at({ entry = e })
                if x then MapBattleWindow.plate(self, e, x, y + s) end
            end
        end
        if hx and view.hovered.entry and not view.menu and not view.drag then
            MapBattleWindow.compare(self, view.hovered.entry, hx, hy + hs)
            -- What a right click on it has the picked ships do.
            local text = view:quickText(view.hovered.entry)
            if text then
                local tw, th = widthOf(text, 10, F.Semibold) + 12 * k, 17 * k
                local tx, ty = math.min(hx + 12 * k, cam.w - tw - 4 * k), math.max(hy - hs - th - 9 * k, 4 * k)
                DrawEx.SimpleRect(tx, ty, tw, th, MapStyle.color(C.Void, 0.93))
                MapStyle.text(text, 10, tx, ty, tw, th, C.UpInk, 1, F.Semibold, 0.5)
            end
        end
    end
    local box = view.box
    if box and math.abs(box.x2 - box.x) + math.abs(box.y2 - box.y) > 4 * k then
        local bx, by = math.min(box.x, box.x2), math.min(box.y, box.y2)
        local bw, bh = math.abs(box.x2 - box.x), math.abs(box.y2 - box.y)
        DrawEx.SimpleRect(bx, by, bw, bh, MapStyle.color(C.UpInk, 0.08))
        DrawEx.SimpleBorder(1, bx, by, bw, bh, MapStyle.color(C.UpInk, 0.7))
    end
end

---The system's layer toggles (`MapView.LAYERS`) in a row at `x`, `y`: each shows or hides its things.
function MapOverlay:drawLayers(x, y)
    local view, k = self.view, MapStyle.scale
    local bw, bh, gap = math.floor(128 * k), math.floor(24 * k), math.floor(6 * k)
    local mp = Input:mouse():position()
    for i, layer in ipairs(view.LAYERS) do
        local bx = x + (i - 1) * (bw + gap)
        local on = view.layers[layer.key]
        local over = mp.x >= bx and mp.x <= bx + bw and mp.y >= y and mp.y <= y + bh
        DrawEx.SimpleRect(bx, y, bw, bh, MapStyle.color(C.Void, 0.75))
        MapStyle.button(bx, y, bw, bh, layer.name:upper(), on and GameMenu.selectedLook() or MapStyle.Button.Off, over, 11)
        self.ui.buttons[#self.ui.buttons + 1] = { x = bx, y = y, w = bw, h = bh,
            action = function() view:toggleLayer(layer.key) end }
    end
end

---The selection's panel: drawn, or with `measure` only its height returned.
function MapOverlay:drawPanel(x, y, w, measure, room)
    local view = self.view
    local d, k = view.data, MapStyle.scale
    local s = view.selected
    local lines, title, note = {}, "", ""
    local accent = C.Ink
    local mode = view.modes[view.mode]
    local keyed = (not s) and view.filter.key ~= nil and view:keyInfo()
    if not s and not keyed then return 0 end
    if keyed then
        title, note, lines = keyed.title or "", keyed.note or "", keyed.lines or {}
        accent = C.Cyan
    elseif s.system then
        local id = s.system
        title = d:label(id)
        local g = d.graph.systems[id]
        local hops = d.hops[id]
        local known = d:known(id)
        note = id == view.here and "You are here"
            or (not known and "Uncharted")
            or (hops and string.format("%d jump%s", hops, hops == 1 and "" or "s") or "Unreachable")
        local mode = view.modes[view.mode]
        if mode.info and known then lines = mode.info(d, id) or {} end
        if not known and d:distanceFromHere(id) then
            lines[#lines + 1] = { "Distance", string.format("%.1f ly", d:distanceFromHere(id)) }
        end
        local c = known and d:civ(id)
        if c and view.mode ~= 2 then
            table.insert(lines, 1, { "Owner", d:factionName(c.owner) or "none", color = c.owner and { d.factionColor(c.owner) } or nil })
        end
        if g.region and known then table.insert(lines, 1, { "Region", g.region }) end
        if known then lines[#lines + 1] = { "Links", tostring(#g.links) } end
        if view.route and #view.route > 1 then
            lines[#lines + 1] = { "Route", string.format("%d jumps", #view.route - 1), color = C.Cyan }
        elseif view.routeBlocked then
            lines[#lines + 1] = { "Route", "None: gates on the way don't work", color = C.DownInk }
        end
        accent = C.Cyan
    elseif s.entry then
        local e = s.entry
        title = e.label
        note = e.kind == "player" and "Your ship" or ((e.kind == "field" or e.kind == "rocks") and "Asteroids")
            or e.sightKind or (e.own and ("Your " .. e.kind)) or (e.kind:gsub("^%l", string.upper))
        accent = C.Cyan
        if e.kind == "player" then
            -- Your ship: what it is, where it is, whose it is.
            local data = e.entity:get(ConstructsComponents.ShipData)
            -- Its class, or else its type's name (the type is an `Enums.ShipType` number).
            local class = data and data:getClass()
            if not class and data then
                for name, value in pairs(Enums.ShipType) do
                    if value == data:getShipType() then class = name end
                end
            end
            if class then lines[#lines + 1] = { "Class", tostring(class) } end
            if view.here and d.names[view.here] then lines[#lines + 1] = { "System", d.names[view.here] } end
        elseif e.remembered then
            lines = view:rememberedLines(e)
        elseif e.kind == "gate" then
            -- A gate: where it leads, its state and whether the link can be crossed (both its gates work).
            lines[#lines + 1] = { "Leads to", d:label(e.gateToward) }
            local state = MapStyle.GateStates[e.gateState]
            lines[#lines + 1] = { "State", state and state.name or e.gateState, color = e.color }
            local _, closed = GateEntrySystem:describe(e.entity)
            lines[#lines + 1] = closed and { "Crossing", "No: " .. closed, color = C.DownInk }
                or { "Crossing", "Open: fly through the ring", color = C.UpInk }
        elseif e.kind == "asteroid" then
            lines = view:rockLines(e)
        elseif e.kind == "battle" then
            lines = MapBattles.lines(e, view.modeSet == "command")
        elseif e.kind == "wreck" or e.kind == "cargo" then
            lines[#lines + 1] = { "Found", e.kind == "wreck" and "Fly close to salvage it" or "Fly close to take it aboard" }
        elseif e.kind == "field" and (e.knownLevel or DiscoveryDefs.Level.Mapped) >= DiscoveryDefs.Level.Surveyed then
            -- An ore field: what it yields, how many rocks, how much of their ore is left.
            lines[#lines + 1] = { "Ore", e.itemName or "Unknown", color = e.color }
            lines[#lines + 1] = { "Rocks", tostring(e.rocks) }
            if e.oreMax > 0 then
                lines[#lines + 1] = { "Ore left", string.format("%d%%", math.floor(100 * e.ore / e.oreMax + 0.5)) }
            end
            lines[#lines + 1] = { "Extent", UniverseScaleConfig:formatDistance((e.radius or 0) * 2) }
        elseif e.kind == "rocks" then
            lines[#lines + 1] = { "Travel drive", "Doesn't run in here" }
            if e.lane then
                local wide = UniverseScaleConfig:toGameUnits(2 * e.lane.radiusM, "starSystem")
                lines[#lines + 1] = { "Clear lane", UniverseScaleConfig:formatDistance(wide) .. " wide" }
            end
            lines[#lines + 1] = { "Extent", UniverseScaleConfig:formatDistance(e.radius * 2) }
        elseif e.kind == "sight" and (e.knownLevel or DiscoveryDefs.Level.Mapped) >= DiscoveryDefs.Level.Surveyed then
            local comet = e.entity:get(SightsComponents.Sight):getSpec().comet
            lines[#lines + 1] = { "Core", UniverseScaleConfig:formatDistance(e.radius * 2) .. " wide, ice and ore" }
            lines[#lines + 1] = { "Tails", UniverseScaleConfig:formatDistance(comet.length) }
            lines[#lines + 1] = { "Travel drive", "Doesn't run by the core" }
        elseif e.kind == "field" then
            lines[#lines + 1] = { "Known", "Located · fly close to survey" }
        elseif (e.knownLevel or DiscoveryDefs.Level.Mapped) >= DiscoveryDefs.Level.Surveyed then
            lines[#lines + 1] = { "Radius", UniverseScaleConfig:formatDistance(e.radius or 0) }
        elseif e.mark and e.knownLevel == DiscoveryDefs.Level.Detected then
            lines[#lines + 1] = { "Known", "Detected · aim the nose at it to resolve" }
        else
            lines[#lines + 1] = { "Known", "Located · fly close to survey" }
        end
        if view.playerShip and not view.same(e.entity, view.playerShip) and e.wx and not e.remembered then
            local ship = view.playerShip:get(PhysicsComponents.RigidBody)
            ship = ship and ship:getRigidBody()
            if ship then
                local p = ship:getPos()
                local dist = math.sqrt((p.x - e.wx) ^ 2 + (p.y - e.wy) ^ 2 + (p.z - e.wz) ^ 2)
                lines[#lines + 1] = { "Distance", UniverseScaleConfig:formatDistance(dist) }
            end
        end
        if e.orbitRadius then lines[#lines + 1] = { "Orbit", UniverseScaleConfig:formatDistance(e.orbitRadius) } end
        local asset = e.own and PlayerAssets:rowOf(e.entity)
        if asset then
            -- One of the player's: what it does, under which orders, its hull. On Command a ship says why too.
            if view.modeSet == "command" and asset.kind == "ship" then
                for i, text in ipairs(MapCommandCard.reason(asset, w - 28 * k)) do
                    table.insert(lines, i, { "", text = text })
                end
            else
                lines[#lines + 1] = { "Doing", asset.activity or "" }
            end
            -- On Command the buttons under the lines show them.
            if asset.orders and view.modeSet ~= "command" then
                lines[#lines + 1] = { "Orders", AssetsRenderSystem.OrderNames[asset.orders] or asset.orders, color = C.UpInk }
            end
            local defense = e.entity:get(ConstructsComponents.Defense)
            if defense and defense:getMaxShield() > 0 then
                lines[#lines + 1] = { "Shield", string.format("%d%%",
                    math.floor(defense:getCurrentShield() / defense:getMaxShield() * 100 + 0.5)), color = C.Holo }
            end
            lines[#lines + 1] = { "Hull", string.format("%d%%", math.floor(asset.hull * 100 + 0.5)),
                color = AssetsRenderSystem.hullColor(asset.hull) }
        end
        if e.shipsHere then
            -- The ships at a station: how many, and the first few by name.
            local names = {}
            for i = 1, math.min(#e.shipsHere, 3) do names[i] = e.shipsHere[i].label end
            local more = #e.shipsHere > 3 and string.format(" +%d", #e.shipsHere - 3) or ""
            lines[#lines + 1] = { "Ships here", table.concat(names, ", ") .. more, color = e.shipsHere[1].color }
        end
        if e.navalBase then lines[#lines + 1] = { "Naval base", e.navalBase } end
        if e.factionName then lines[#lines + 1] = { "Faction", (e.factionName:gsub("^the ", "")), color = e.factionColor } end
        -- The legend of the past it is named for, once the player knows the story.
        for _, row in ipairs(LegendLore.rowsFor(e.entity, e.fieldIndex)) do lines[#lines + 1] = row end
        -- Its colonies: a colony port's, or a surveyed planet's.
        if e.kind == "station" or (e.knownLevel or DiscoveryDefs.Level.Mapped) >= DiscoveryDefs.Level.Surveyed then
            for _, row in ipairs(ColonyInfo.rowsFor(e.entity)) do
                -- Its owner in the colour the map gives the history's faction of that name.
                if row.color and d.model then
                    for id, f in pairs(d.model.factions or {}) do
                        if f.name:gsub("^the ", "") == row[2] then row.color = { d.factionColor(id) } end
                    end
                end
                lines[#lines + 1] = row
            end
        end
        if e.stance and e.kind ~= "player" then
            local stanceColor = ({ hostile = C.DownInk, friendly = C.UpInk, own = C.Cyan, neutral = C.Warn })[e.stance]
            lines[#lines + 1] = { "Stance", (e.stance:gsub("^%l", string.upper)), color = stanceColor }
        end
        -- What the mode tells of it.
        local bodyInfo = view:systemMode().bodyInfo
        if bodyInfo then
            local told = {}
            for _, l in ipairs(lines) do told[l[1]] = true end
            if view.modeSet == "command" and asset then
                told["Orders"], told["Doing"] = told["Orders"] or asset.orders ~= nil, true
            end
            for _, l in ipairs(bodyInfo(view, e) or {}) do
                if not told[l[1]] or l[1] == "" then lines[#lines + 1] = l end
            end
        end
    end
    local rowH = math.floor(22 * k)
    local pilotAction = s and (s.entry or (s.system and view:pilotTarget())) and view:pilotAction()
    local footer = pilotAction and 40 * k or 0
    -- A system next door, for a ship that opens wormholes by itself.
    local wormhole = view:wormholeAction()
    if wormhole then footer = footer + (pilotAction and 30 or 40) * k end
    -- A battle: the player's ships can be sent there.
    local sendTitle, send
    if s and s.entry and s.entry.kind == "battle" then sendTitle, send = MapBattles.sendAction(s.entry) end
    if send then footer = footer + ((pilotAction or wormhole) and 30 or 40) * k end
    local battle = view.modeSet == "command" and s and s.entry and MapBattles.reportOf(s.entry) or nil
    if battle then footer = footer + ((pilotAction or wormhole or send) and 30 or 40) * k end
    -- A living realm: its leader can be talked to, and the page Realms tells more.
    local realm = keyed and keyed.realm
    if realm then footer = footer + 40 * k end
    -- One of the player's fleet, on Command: what it can be told.
    local ordered = view.modeSet == "command" and s and s.entry and s.entry.own and s.entry.kind == "ship"
        and PlayerFleet:commands(s.entry.entity) and { s.entry.entity } or nil
    local ordersH = ordered and MapCommandCard.orders(self, ordered, 0, 0, w - 28 * k, true) + 6 * k or 0
    footer = footer + ordersH
    -- No taller than its room: its lines scroll (`MapScroll`), the title and the footer stay.
    local heights = {}
    for i = 1, #lines do heights[i] = rowH end
    local chrome = 34 * k + 6 * k + 10 * k + footer
    local scrollId = "panel:" .. tostring(title)
    local first, count, linesH = MapScroll.window(scrollId, heights, (room or math.huge) - chrome)
    local hgt = chrome + linesH
    if measure then return hgt end
    MapStyle.panel(x, y, w, hgt)
    if view.modeSet == "command" then
        -- A click between the card's buttons is none on the map under it.
        self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = y, w = w, h = hgt, ground = true,
            action = function() end }
    end
    local ly = MapStyle.head(x, y, w - 14 * k, title, note, accent)
    MapScroll.bar(scrollId, x, ly, w, linesH, first, count, #lines)
    for i = first, first + count - 1 do
        local l = lines[i]
        local c = l.color
        if l.go then
            -- A line to click: a place to go to.
            local rx, rw = x + 8 * k, w - 16 * k
            local mp = Input:mouse():position()
            if mp.x >= rx and mp.x <= rx + rw and mp.y >= ly and mp.y <= ly + rowH then
                DrawEx.SimpleRect(rx, ly, rw, rowH, MapStyle.color(C.Raise, 0.8))
            end
            self.ui.buttons[#self.ui.buttons + 1] = { x = rx, y = ly, w = rw, h = rowH, action = function() l.go(view) end }
        end
        if l.bar then
            -- A bar of two parts: the first's, then the rest.
            local bx, bw, by, bh = x + 14 * k, w - 28 * k, ly + rowH * 0.5 - 3 * k, 6 * k
            DrawEx.SimpleRect(bx, by, bw * l.bar - k, bh, MapStyle.color(l.from))
            DrawEx.SimpleRect(bx + bw * l.bar + k, by, bw * (1 - l.bar) - k, bh, MapStyle.color(l.to))
        elseif l.text then
            MapStyle.text(l.text, 13, x + 14 * k, ly, w - 28 * k, rowH, C.Ink, 1, F.Regular)
        elseif l.color then
            DrawEx.SimpleRect(x + 14 * k, ly + rowH * 0.5 - 3 * k, 6 * k, 6 * k, MapStyle.color(c))
            MapStyle.row(x + 26 * k, ly, w - 40 * k, rowH, l[1], l[2], c)
        else
            MapStyle.row(x + 14 * k, ly, w - 28 * k, rowH, l[1], l[2])
        end
        ly = ly + rowH
    end
    if ordered then
        MapCommandCard.orders(self, ordered, x + 14 * k, ly + 6 * k, w - 28 * k)
        ly = ly + ordersH
    end
    if footer - ordersH > 0 then
        DrawEx.SimpleRect(x + 1, ly + 4 * k, w - 2, 1, MapStyle.color(C.Line3))
        local bx, by, bw, bh = x + 14 * k, ly + 10 * k, w - 28 * k, 24 * k
        if pilotAction then
            self:pilotButton(bx, by, bw, bh,
                pilotAction == "engage" and (view:pilotJumps() and "JUMP THROUGH THE GATE" or "AUTOPILOT TO IT") or "CANCEL AUTOPILOT",
                GeneralActions.AutoPilotToggle,
                function() view:runPilotAction() end, pilotAction == "engage")
            by = by + 30 * k
        end
        if wormhole then
            local isStop = wormhole == "stop"
            MapStyle.button(bx, by, bw, bh, isStop and "BREAK OFF THE WORMHOLE" or "OPEN A WORMHOLE THERE",
                MapStyle.Button.Plain, pointerIn(bx, by, bw, bh), 12)
            self.ui.buttons[#self.ui.buttons + 1] = { x = bx, y = by, w = bw, h = bh,
                action = function() view:runWormholeAction() end }
            by = by + 30 * k
        end
        if send then
            local mp = Input:mouse():position()
            local over = mp.x >= bx and mp.x <= bx + bw and mp.y >= by and mp.y <= by + bh
            MapStyle.button(bx, by, bw, bh, sendTitle:upper(), MapStyle.Button.Plain, over, 12)
            self.ui.buttons[#self.ui.buttons + 1] = { x = bx, y = by, w = bw, h = bh, action = send }
            by = by + 30 * k
        end
        if realm then
            local half = (bw - 8 * k) * 0.5
            for i, button in ipairs({ { "TALK TO THEM", true }, { "MORE", false } }) do
                local rx = bx + (i - 1) * (half + 8 * k)
                MapStyle.button(rx, by, half, bh, button[1], MapStyle.Button.Plain, pointerIn(rx, by, half, bh), 12)
                self.ui.buttons[#self.ui.buttons + 1] = { x = rx, y = by, w = half, h = bh,
                    action = function() require("Modules.Map.Screens.RealmsPage").open(realm, button[2]) end }
            end
        end
        if battle then
            MapStyle.button(bx, by, bw, bh, "BOTH SIDES IN DETAIL", GameMenu.selectedLook(), pointerIn(bx, by, bw, bh), 12)
            self.ui.buttons[#self.ui.buttons + 1] = { x = bx, y = by, w = bw, h = bh,
                action = function() MapBattleWindow.open(view, battle) end }
        end
    end
    return hgt
end

---Whether the legend is the system's (`MapMode.systemLegend`): the mode has one and the view is in
---the system more than out at the galaxy.
function MapOverlay:systemLegendShown()
    local view = self.view
    local mode = view:systemMode()
    return mode.systemLegend ~= nil and view.entries ~= nil and (view.data.count == 0 or view:systemAlpha() > 0.5)
end

---The legend's entries the search leaves (all without a search).
function MapOverlay:legendEntries()
    local view = self.view
    -- Made once a style write, system scan and search: a mode's legend can list hundreds of factions.
    local cache = self.legendCache
    local q = view.filter.query:lower()
    local inSystem = self:systemLegendShown()
    -- A filter's key is its legend's: the system's and the galaxy's keys mean different things.
    if self.legendInSystem ~= nil and self.legendInSystem ~= inSystem and view.filter.key ~= nil then
        view:setFilter(nil)
    end
    self.legendInSystem = inSystem
    local stamp = inSystem and view.scanStamp or 0
    local mode = view.modes[view.mode]
    if cache and cache.mode == mode and cache.query == q and cache.stamp == stamp then return cache.list end
    local list
    if inSystem then
        list = mode.systemLegend(view) or {}
        -- A filter whose entry is gone (its last place turned out to hold something else) goes with it.
        local key, there = view.filter.key, false
        for _, item in ipairs(list) do there = there or item.key == key end
        if key ~= nil and not there then view:setFilter(nil) end
    else
        list = (mode.legend and view.data.count > 0) and mode.legend(view.data) or {}
    end
    if q ~= "" then
        local kept = {}
        for _, item in ipairs(list) do
            if item[4]:lower():find(q, 1, true) then kept[#kept + 1] = item end
        end
        list = kept
    end
    self.legendCache = { mode = mode, query = q, stamp = stamp, list = list }
    return list
end

local LEGEND_ROWS, COMMAND_ROWS = 14, 7

-- The key to the jump lines' looks: state (`GalaxyRoute.knownGates`, "unknown" for none known), name,
-- swatch colour and whether it is dashed.
local LINK_KEY = {
    { "active", "Gate", { 0.8, 0.86, 0.95 } },
    { "damaged", "Damaged gate", MapStyle.GateStates.damaged.color },
    { "closed", "Closed gate", MapStyle.GateStates.closed.color, true },
    { "building", "Gate being built", MapStyle.GateStates.building.color, true },
    { "derelict", "Derelict gate", MapStyle.GateStates.derelict.color, true },
    { "none", "No gate", { 0.45, 0.55, 0.7 }, true },
    { "unknown", "Gates unknown", { 0.36, 0.44, 0.58 } },
}

-- Command's layer buttons, in short, in the order they stand.
local SHOWN = { { "own", "YOURS" }, { "traffic", "OTHERS" }, { "asteroids", "ROCKS" } }

---What the map shows on Command, at the head of its legend: the system's layers and the search, then the modes that
---colour it by something else than whose it is (again: back to that), with what the shown one tells. Drawn at `x`,
---`y`, `w` wide, or with `measure` only its height returned.
---@return number
function MapOverlay:drawShown(x, y, w, measure)
    local view, k = self.view, MapStyle.scale
    local rowH, gap = math.floor(24 * k), math.floor(4 * k)
    local hgt = 2 * (rowH + gap) + 20 * k
    if measure then return hgt end
    local selected = GameMenu.selectedLook()
    local bw = (w - 3 * gap) / 4
    local function button(i, row, title, look, action)
        local bx, by = x + (i - 1) * (bw + gap), y + row * (rowH + gap)
        MapStyle.button(bx, by, bw, rowH, title, look, pointerIn(bx, by, bw, rowH), 10)
        self.ui.buttons[#self.ui.buttons + 1] = { x = bx, y = by, w = bw, h = rowH, action = action }
    end
    for i, layer in ipairs(SHOWN) do
        button(i, 0, layer[2], view.layers[layer[1]] and selected or MapStyle.Button.Plain,
            function() view:toggleLayer(layer[1]) end)
    end
    button(4, 0, "FIND  /", view.filter.searching and selected or MapStyle.Button.Plain, function() view:beginSearch() end)
    for i = 2, #view.modes do
        button(i - 1, 1, view.modes[i].name:upper(), view.mode == i and selected or MapStyle.Button.Plain,
            function() view:setMode(view.mode == i and 1 or i) end)
    end
    local hint = view.modes[view.mode].hint
    if hint then
        MapStyle.text(MapStyle.fit(hint, F.Regular, 11, w), 11, x, y + 2 * (rowH + gap), w, 16 * k, C.Ink3, 1, F.Regular)
    end
    return hgt
end

---The mode's legend, its bottom at `bottom`: a search field, and its entries as rows a click filters
---the map by (again: clears it). Drawn, or with `measure` only its height returned.
function MapOverlay:drawLegend(x, bottom, measure)
    local view = self.view
    local mode, k = view.modes[view.mode], MapStyle.scale
    local inSystem = self:systemLegendShown()
    local command = view.modeSet == "command"
    if not command and not inSystem and (view.data.count == 0 or not mode.legend) then return 0 end
    local list = self:legendEntries()
    local shown = math.min(#list, command and COMMAND_ROWS or LEGEND_ROWS)
    local rowH = math.floor(20 * k)
    local w = math.floor((command and 320 or 280) * k)
    -- Command's search opens with its button.
    local searching = not command or view.filter.searching or view.filter.query ~= ""
    local searchH = searching and math.floor(28 * k) or 0
    local shownH = command and self:drawShown(0, 0, w, true) or 0
    local more = #list > shown and rowH or 0
    -- Under the mode's entries, the jump lines' looks that are on the map, two a row.
    local links = self.linkKey or {}
    self.linkKey = links
    local nLinks = 0
    for _, key in ipairs(LINK_KEY) do
        if view.linkStates and view.linkStates[key[1]] then
            nLinks = nLinks + 1
            links[nLinks] = key
        end
    end
    local linkH = nLinks > 0 and (math.ceil(nLinks / 2) * rowH + 6 * k) or 0
    local hgt = 34 * k + 8 * k + shownH + searchH + 6 * k + math.max(shown, 1) * rowH + more + linkH + 8 * k
    if measure then return hgt end
    local y = bottom - hgt
    MapStyle.panel(x, y, w, hgt, 0.88)
    local title = inSystem and (mode.name .. " · " .. (view.here and view.data.names[view.here] or "this system")) or mode.name
    local ly
    if command then
        self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = y, w = w, h = hgt, ground = true,
            action = function() end }
        ly = MapStyle.head(x, y, w, "Show on map", view.filter.key ~= nil and "filtered" or nil)
        -- The active plane's height, which Shift and the wheel move.
        if view:planeShown() then
            MapStyle.text("plane: " .. view:planeText():lower(), 12, x, y, w - 14 * k, 34 * k, GameMenu.accent(), 1, F.Regular, 1)
        end
        self:drawShown(x + 12 * k, ly, w - 24 * k)
        ly = ly + shownH
    else
        ly = MapStyle.head(x, y, w - 14 * k, title, view.filter.key ~= nil and "Filtered" or "Click to filter")
    end
    -- The search field.
    local sx, sw = x + 12 * k, w - 24 * k
    local f = view.filter
    local mp = Input:mouse():position()
    local over = mp.x >= sx and mp.x <= sx + sw and mp.y >= ly and mp.y <= ly + searchH
    if searching then
        DrawEx.SimpleRect(sx, ly, sw, searchH, MapStyle.color(f.searching and C.HoloDim or C.Void, f.searching and 1 or 0.7))
        DrawEx.SimpleBorder(1, sx, ly, sw, searchH, MapStyle.color(f.searching and C.Holo or (over and C.Line2 or C.Line)))
        local caret = (f.searching and math.floor(view.time * 2) % 2 == 0) and "|" or ""
        if f.query == "" and not f.searching then
            MapStyle.text("Search systems and names    /", 12, sx + 10 * k, ly, sw, searchH, C.Ink3, 1, F.Regular)
        else
            MapStyle.text(f.query .. caret, 13, sx + 10 * k, ly, sw, searchH, C.Ink, 1, F.Medium)
        end
        self.ui.buttons[#self.ui.buttons + 1] = { x = sx, y = ly, w = sw, h = searchH,
            action = function() view:beginSearch() end }
    end
    ly = ly + searchH + 6 * k
    for i = 1, shown do
        local item = list[i]
        local c = { item[1], item[2], item[3], 1 }
        local keyed = item.key ~= nil
        local active = keyed and f.key == item.key
        local rx, rw = x + 8 * k, w - 16 * k
        local rowOver = keyed and mp.x >= rx and mp.x <= rx + rw and mp.y >= ly and mp.y <= ly + rowH
        if active then
            DrawEx.SimpleRect(rx, ly, rw, rowH, MapStyle.color(C.HoloDim))
            DrawEx.SimpleBorder(1, rx, ly, rw, rowH, MapStyle.color(C.Holo, 0.8))
        elseif rowOver then
            DrawEx.SimpleRect(rx, ly, rw, rowH, MapStyle.color(C.Raise, 0.8))
        end
        local dim = (f.key ~= nil and not active) and 0.5 or 1
        DrawEx.SimpleRect(x + 16 * k, ly + rowH * 0.5 - 3 * k, 12 * k, 6 * k, MapStyle.color(c, dim))
        local tx = x + 36 * k
        if item.emblem then
            Emblems.draw(view.data.model, view.data.graph, item.emblem, tx - 2 * k, ly + k, rowH - 2 * k, dim)
            tx = tx + rowH
        end
        MapStyle.text(item[4], 12, tx, ly, x + w - 54 * k - tx, rowH, active and C.Cyan or C.Ink2, dim, F.Regular)
        if item.count then
            MapStyle.text(tostring(item.count), 12, x, ly, w - 16 * k, rowH, C.Ink3, dim, F.Number, 1)
        end
        if keyed then
            local key = item.key
            self.ui.buttons[#self.ui.buttons + 1] = { x = rx, y = ly, w = rw, h = rowH, action = function() view:setFilter(key) end }
        end
        ly = ly + rowH
    end
    if shown == 0 then
        local empty = (f.query == "" and inSystem) and "Nothing of this in the system" or "Nothing matches"
        MapStyle.text(empty, 12, x + 16 * k, ly, w, rowH, C.Ink3, 1, F.Regular)
    end
    if more > 0 then
        MapStyle.text(string.format("+%d more: search to narrow", #list - shown), 11, x + 16 * k, ly + (shown == 0 and rowH or 0), w, rowH, C.Ink3, 1, F.Regular)
    end
    local top = y + hgt - linkH - 4 * k
    for i = 1, nLinks do
        local key = links[i]
        local lx, rowY = x + 16 * k + ((i - 1) % 2) * w * 0.5, top + math.floor((i - 1) / 2) * rowH
        local c = MapStyle.color({ key[3][1], key[3][2], key[3][3], 1 })
        local mid = rowY + rowH * 0.5 - k
        if key[4] then
            DrawEx.SimpleRect(lx, mid, 4 * k, 2 * k, c)
            DrawEx.SimpleRect(lx + 8 * k, mid, 4 * k, 2 * k, c)
        else
            DrawEx.SimpleRect(lx, mid, 12 * k, 2 * k, c)
        end
        MapStyle.text(key[2], 11, lx + 18 * k, rowY, w * 0.5 - 30 * k, rowH, C.Ink3, 1, F.Regular)
    end
    return hgt
end

---The territories' names across their space: large, faint capitals at the middle of each, those of
---the filtered faction bright.
function MapOverlay:drawRegions(alpha)
    local view = self.view
    local d, cam, k = view.data, view.camera, MapStyle.scale
    local plane, hs = d.planeY or 0, view.heightScale
    -- The largest territories name themselves first; a name that would cover another is made
    -- smaller once, else left out.
    local order = self.regionOrder
    if order ~= view.regions then
        table.sort(view.regions, function(a, b)
            if #a.ids ~= #b.ids then return #a.ids > #b.ids end
            return a.key < b.key
        end)
        self.regionOrder = view.regions
    end
    -- The largest ones only: past them a name has no room anyway, and each costs a placement.
    for idx, r in ipairs(view.regions) do
        if idx > MAX_REGION_NAMES and view.filter.key ~= r.key then goto continue end
        local n = #r.ids
        if n >= 3 then
            local x, y = cam:project(r.x, plane + (r.y - plane) * hs, r.z)
            if x then
                local active = view.filter.key == r.key
                local faded = view.filter.key ~= nil and not active
                local text = r.text
                local size = Math.Clamp(11 + math.sqrt(n) * 2.2, 13, 26)
                local placed = false
                for _ = 1, 2 do
                    local tw = widthOf(text, size, F.Semibold)
                    local th = (size + 6) * k
                    if active or self:place(x - tw * 0.5, y - th * 0.5, tw, th) then
                        local cr, cg, cb = d.factionColor(r.key)
                        local a = alpha * (active and 0.95 or (faded and 0.12 or 0.42))
                        local c = { 0.6 + 0.4 * cr, 0.6 + 0.4 * cg, 0.6 + 0.4 * cb, 1 }
                        self:addLabel("region", r, text, size, x, y, x - tw * 0.5, y - th * 0.5, tw + 4, th, c, a, F.Semibold)
                        -- Its emblem over its name, where there is room.
                        local side = (size + 20) * k
                        local top = -th * 0.5 - side
                        if r.emblem and (active or self:place(x - side * 0.5, y + top, side, side - 4 * k)) then
                            local l = self.labelList[#self.labelList]
                            l.emblem, l.emblemSize, l.emblemDy = r.emblem, side, top
                        end
                        placed = true
                        break
                    end
                    size = math.max(11, size * 0.72)
                end
            end
        end
        ::continue::
    end
end

---A button named with its key (`binding`'s, as Settings > Keybinding names it); a click runs `action`.
---@param primary boolean|nil drawn as the panel's main action
function MapOverlay:pilotButton(x, y, w, h, title, binding, action, primary)
    local mp = Input:mouse():position()
    local over = mp.x >= x and mp.x <= x + w and mp.y >= y and mp.y <= y + h
    local keys = ControlsHelp.keysOf(binding)
    local look = primary and MapStyle.Button.Selected or MapStyle.Button.Plain
    MapStyle.button(x, y, w, h, keys ~= "" and (title .. "   " .. keys) or title, look, over, 12)
    self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = y, w = w, h = h, action = action }
end

---Command's active plane (`MapTactical`), in the player's system: a patch of its grid round the
---cursor where the cursor's ray meets it, a drop line to the system's plane under that point, and the
---plane's height beside it (and in the legend's head).
---@param onControl boolean Whether the cursor is over a control
function MapOverlay:drawPlane(onControl)
    local view = self.view
    if not view:planeShown() then return end
    -- The close look's rings show the plane while it goes along with the lead ship: then only the point shows that the
    -- picked ships can be sent to.
    local rides = view.planeRides and view:closeAlpha() > 0.5
    if rides and #PlayerFleet.selection.ids == 0 then return end
    local k, cam = MapStyle.scale, view.camera
    local accent = GameMenu.accent()
    -- The patch, while the cursor is over the map and not over a control (`view.planeProbe`: a fixed
    -- point of the screen in its place, for captures).
    local mp = view.planeProbe or Input:mouse():position()
    local onMark = view.hovered and not view.hovered.surface
    if not view.planeProbe and (onMark or onControl) then return end
    local x, py, z = view:cursorOnPlane(mp.x, mp.y)
    if not x then return end
    local _, _, d = cam:project(x, py, z)
    if not d then return end
    -- A round cell of about 56 px at the cursor.
    local cell = 56 * k * d / math.max(cam:pixels(1, d), 1e-30)
    local p = 10 ^ math.floor(math.log10(cell))
    cell = (cell / p < 2.5 and 2 or cell / p < 5 and 5 or 10) * p
    local gx, gz = math.floor(x / cell + 0.5) * cell, math.floor(z / cell + 0.5) * cell
    local n = 4
    for i = rides and 1 or -n, rides and 0 or n do
        local fade = 1 - math.abs(i) / (n + 1)
        local col = MapStyle.color(accent, 0.6 * fade)
        local ax, ay = cam:project(gx + i * cell, py, gz - n * cell)
        local bx, by = cam:project(gx + i * cell, py, gz + n * cell)
        if ax and bx then DrawEx.SimpleLine(ax, ay, bx, by, col, 1) end
        ax, ay = cam:project(gx - n * cell, py, gz + i * cell)
        bx, by = cam:project(gx + n * cell, py, gz + i * cell)
        if ax and bx then DrawEx.SimpleLine(ax, ay, bx, by, col, 1) end
    end
    -- The drop line to the system's plane, when the active plane is off it.
    local _, eclY = view:systemCenter()
    local hx, hy = cam:project(x, py, z)
    if math.abs(view:planeHeight()) > 0 then
        local ex, ey = cam:project(x, eclY, z)
        if hx and ex then
            DrawEx.SimpleLine(hx, hy, ex, ey, MapStyle.color(accent, 0.5), 1)
            DrawEx.SimpleRect(ex - 2 * k, ey - 1, 4 * k, 2, MapStyle.color(accent, 0.6))
        end
    end
    if hx then
        DrawEx.SimpleRect(hx - 3 * k, hy - 3 * k, 6 * k, 6 * k, MapStyle.color(accent, 0.9))
        MapStyle.text(view:planeText(), 10, hx + 10 * k, hy - 18 * k, 160 * k, 16 * k, accent, 0.9, F.Number)
        -- What a right click there does.
        local at, ships = view:moveSpot(mp.x, mp.y)
        if at then
            MapStyle.text(#ships == 1 and "MOVE 1 SHIP" or string.format("MOVE %d SHIPS", #ships), 10, hx + 10 * k,
                hy + 2 * k, 160 * k, 16 * k, C.UpInk, 0.9, F.Semibold)
        end
    end
end

---The menu a right click opened (`view.menu`), at the cursor, over everything: what the selection
---is, then a row for each thing to do with it and its key. Closes itself when the selection changes.
function MapOverlay:drawMenu(sw, sh)
    local view = self.view
    local menu, s = view.menu, view.selected
    if not menu then return end
    -- A menu of its own rows, or the selection's.
    local items = menu.items and menu.items() or s and view:menuItems() or {}
    local was = menu.target
    local same = menu.items ~= nil or s and (was.system and was.system == s.system
        or (was.entry and s.entry and view.same(was.entry.entity, s.entry.entity)))
    if #items == 0 or not same then
        view.menu = nil
        return
    end
    local k = MapStyle.scale
    local fleet = view:menuShips()
    local title = menu.title or fleet and string.format("%d ships", #fleet)
        or s.entry and s.entry.label or (s.system and view.data:label(s.system)) or ""
    local rowH, headH, w = math.floor(26 * k), math.floor(28 * k), math.floor((view.modeSet == "command" and 300 or 230) * k)
    local hgt = headH + #items * rowH + math.floor(6 * k)
    local x = math.min(menu.x + 6 * k, sw - w - 8 * k)
    local y = math.min(menu.y + 6 * k, sh - hgt - 8 * k)
    MapStyle.panel(x, y, w, hgt)
    self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = y, w = w, h = hgt, ground = true,
        action = function() end }
    MapStyle.text(title:upper(), 11, x + 12 * k, y, w - 24 * k, headH, C.Ink3, 1, F.Semibold)
    local mp = Input:mouse():position()
    for i, item in ipairs(items) do
        local iy = y + headH + (i - 1) * rowH
        local off = item.off
        local over = not off and mp.x >= x and mp.x <= x + w and mp.y >= iy and mp.y < iy + rowH
        if over then DrawEx.SimpleRect(x + 1, iy, w - 2, rowH, MapStyle.color(C.Raise)) end
        MapStyle.text(item[1], 13, x + 12 * k, iy, w - 24 * k, rowH, off and C.Ink3 or over and C.Cyan or C.Ink, 1,
            F.Medium)
        if off then
            MapStyle.text(off, 11, x + 12 * k, iy, w - 24 * k, rowH, C.Ink3, 1, F.Regular, 1)
        elseif item[3] then
            MapStyle.text(ControlsHelp.keysOf(item[3]), 11, x + 12 * k, iy, w - 24 * k, rowH, C.Ink3, 1, F.Semibold, 1)
        elseif item.hint then
            MapStyle.text(item.hint, 11, x + 12 * k, iy, w - 24 * k, rowH, C.Ink3, 1, F.Regular, 1)
        end
        if not off then
            self.ui.buttons[#self.ui.buttons + 1] = { x = x, y = iy, w = w, h = rowH, action = item[2] }
        end
    end
end

-- The travel drive's states as the strip names them.
local DRIVE_STATE = { idle = "Ready", charging = "Charging", active = "Engaged" }

---The flight strip, while the map flies the ship (`view.pilot`): the autopilot (its target, or off) and
---the travel drive (its state), each with its button. Returns its height; with `measure` it only
---measures.
---@return number
function MapOverlay:drawFlight(x, y, w, measure)
    local view = self.view
    local pilot, k = view.pilot, MapStyle.scale
    if not pilot then return 0 end
    local rowH, pad = math.floor(30 * k), math.floor(10 * k)
    local hgt = pad * 2 + rowH * 2
    if measure then return hgt end
    MapStyle.panel(x, y, w, hgt)
    local bw, bh = math.floor(112 * k), math.floor(22 * k)
    local tx, tw, bx = x + 14 * k, w - bw - 36 * k, x + w - bw - 14 * k
    -- The autopilot: where it flies, and a button that cancels it.
    local ry = y + pad
    local active, waiting = pilot.active(), pilot.waiting()
    MapStyle.text(waiting and "AUTOPILOT AFTER UNDOCKING" or "AUTOPILOT", 11, tx, ry, tw, rowH * 0.5, C.Ink3, 1,
        F.Semibold)
    MapStyle.text(active and pilot.targetName() or "Off", 13, tx, ry + rowH * 0.45, tw, rowH * 0.55,
        active and not waiting and C.Cyan or C.Ink2, 1, F.Medium)
    if active then
        self:pilotButton(bx, ry + (rowH - bh) * 0.5, bw, bh, "CANCEL", GeneralActions.AutoPilotToggle, pilot.cancel)
    end
    -- The travel drive: its state, and a button that engages or stops it while the player flies.
    ry = ry + rowH
    local state, canToggle = pilot.drive()
    MapStyle.text("TRAVEL DRIVE", 11, tx, ry, tw, rowH * 0.5, C.Ink3, 1, F.Semibold)
    local text = state and (DRIVE_STATE[state] or (state:gsub("^%l", string.upper))) or "None"
    if state and not canToggle and active and not waiting then text = text .. " · autopilot's" end
    MapStyle.text(text, 13, tx, ry + rowH * 0.45, tw, rowH * 0.55, state == "active" and C.Cyan or C.Ink2, 1, F.Medium)
    if state and canToggle then
        self:pilotButton(bx, ry + (rowH - bh) * 0.5, bw, bh, state == "idle" and "ENGAGE" or "STOP",
            ShipActions.TravelDrive, pilot.toggleDrive, state == "idle")
    end
    return hgt
end

---A scale bar at the bottom right: a round length near a ninth of the screen at the focus.
function MapOverlay:drawScale(w, h)
    local view = self.view
    local cam, k = view.camera, MapStyle.scale
    local perPx = cam.dist / (cam.focal * cam.h * 0.5)
    local target = perPx * w * 0.11
    local sysA = view.sysAlpha or 1
    local label, length
    if sysA > 0.5 and view.sysScale then
        local gu = target / view.sysScale
        local p = 10 ^ math.floor(math.log10(gu))
        local m = gu / p >= 5 and 5 or (gu / p >= 2 and 2 or 1)
        length = m * p * view.sysScale / perPx
        label = UniverseScaleConfig:formatDistance(m * p)
    else
        local p = 10 ^ math.floor(math.log10(math.max(target, 1e-9)))
        local m = target / p >= 5 and 5 or (target / p >= 2 and 2 or 1)
        length = m * p / perPx
        label = string.format("%g ly", m * p)
    end
    local x1, y = w - 30 * k, h - 48 * k
    local x0 = x1 - length
    local c = MapStyle.color(C.Ink2, 0.85)
    DrawEx.SimpleLine(x0, y, x1, y, c, 1.5)
    DrawEx.SimpleLine(x0, y - 5 * k, x0, y + 5 * k, c, 1.5)
    DrawEx.SimpleLine(x1, y - 5 * k, x1, y + 5 * k, c, 1.5)
    MapStyle.text(label, 13, x0, y - 22 * k, length, 16 * k, C.Ink2, 1, F.Number, 0.5)
end

return MapOverlay
