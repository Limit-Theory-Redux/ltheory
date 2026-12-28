local DrawEx = require("UI.DrawEx")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local QueryKinds = require("Shared.Query.QueryKinds")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local MapStyle = require("Modules.Map.MapStyle")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
local NamedPlaces = require("Modules.Discovery.Managers.NamedPlaces")
local DiscoverySystem = require("Modules.Discovery.Systems.DiscoverySystem")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local ShipActions = require("Input.ActionBindings.ShipActions")
local ControlsHelp = require("Input.ControlsHelp")
local PanelNews = require("Modules.UI.PanelNews")
local ScanReads = require("Modules.Sensors.Managers.ScanReads")
local ScreenEvents = require("Shared.Helpers.ScreenEvents")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")

local Level = DiscoveryDefs.Level
local C, F = MapStyle.Color, MapStyle.Font

-- Design: doc/script/discovery.md

---Draws discovery over the flight view, immediately (Imm), in the docked screens' style (`MapStyle`):
--- - the strip at the bottom left: the system scan's key and charge, the system's things found of
---   those the last scan counted, the resolve or survey under way, and how far the system is
---   explored (`Atlas`);
--- - a ring round each detected thing where it may be, "Unknown signal", and a mark on each located
---   signal with its kind or name;
--- - a card for each first discovery, each examined signal's log and the last entry of each of its battle's
---   captains the player flies up to or scans.
---@class DiscoveryRenderSystem
local DiscoveryRenderSystem = Class("DiscoveryRenderSystem", function(self)
    ---@type { title: string, text: string, eyebrow: string }[]
    self.cards = {}
    self.card = nil
    self.cardAt = 0
    self.unsubscribe = nil
    self.news = PanelNews()
end)

-- A card shows for this long, and longer for each line of its text past the first.
local CARD_S, LINE_S, FADE_IN, FADE_OUT = 5, 2.5, 0.25, 0.6
local CARD_W, CARD_TEXT, LINE_H = 440, 12, 18
-- The most lines of a card's title and text; past them it ends in "…".
local TITLE_LINES, TEXT_LINES = 2, 10
-- What a card that comes up is on the screen, by its eyebrow; the others are text that appears.
local MOMENTS = { ["SIGNAL LOCATED"] = "contact", ["WAR FRONT"] = "news" }
-- About how wide "Unknown signal" is.
local UNKNOWN_W = 90
local RING_SEGMENTS = 48
-- The signal's colour: a pale cyan, apart from the missions' violet.
local SIGNAL = { 0.55, 0.9, 0.95 }

local color = MapStyle.color

---Listens for the discoveries worth a card (while discovery is on).
function DiscoveryRenderSystem:listen()
    self:clear()
    if not Knowledge:enabled() then return end
    local offDiscovered = WorldEvents:subscribe("Discovered", function(e) self:onDiscovered(e) end)
    local offExamined = WorldEvents:subscribe("Examined", function(e) self:onExamined(e) end)
    local offScanned = WorldEvents:subscribe("SystemScanned", function(e)
        self.cards[#self.cards + 1] = { eyebrow = "SYSTEM SCAN", title = string.format("%d new signal%s", e.found,
            e.found == 1 and "" or "s"), text = self:countsText() or "" }
    end)
    -- A war front's strike wing coming through its gate (`WarFrontSystem`).
    local offWar = WorldEvents:subscribe("WarStrike", function(e)
        local Factions = require("Modules.Factions.Components")
        local faction = e.attacker:get(Factions.Faction)
        local name = e.target:get(require("Modules.Core.Components.NameComponent"))
        self.cards[#self.cards + 1] = { eyebrow = "WAR FRONT", title = string.format("%s %s", faction and faction:getName() or "Enemy", e.wave:lower()),
            text = string.format("%d ships through the gate, attacking %s", e.ships, name and name:getName() or "a station") }
    end)
    local offRead = WorldEvents:subscribe("Scanned", function(e)
        if e.level >= ScanReads.Full then self:onLogRead(e.entity) end
    end)
    self.unsubscribe = function() offDiscovered() offExamined() offScanned() offWar() offRead() end
end

---Forgets the cards and stops listening (the game ended).
function DiscoveryRenderSystem:clear()
    if self.unsubscribe then self.unsubscribe() end
    self.unsubscribe, self.cards, self.card = nil, {}, nil
    self.news:clear()
end

---An entity's own name, or nil.
local function nameOfEvent(e)
    return e.space == "field" and NamedPlaces.fieldName(e.key) or DiscoveryThings.fullName(e.what, e.entity)
end

function DiscoveryRenderSystem:onDiscovered(e)
    if e.first and e.level >= Level.Surveyed and e.how ~= "start" then
        self.cards[#self.cards + 1] = {
            eyebrow = "FIRST DISCOVERY", title = nameOfEvent(e),
            text = string.format("%s · %s · sell the data at a cartographic agency", DiscoveryThings.kindName(e.what, e.entity),
                DiscoveryDefs.levelName(e.level)),
        }
    elseif e.what == "signal" and e.level == Level.Located and e.how ~= "start" then
        self.cards[#self.cards + 1] = { eyebrow = "SIGNAL LOCATED", title = DiscoveryThings.kindName(e.what, e.entity),
            text = "Fly close to survey it" }
    end
end

---A card for the last entry in the log of a ship of the history's (`WreckLogComponent.history`).
---@param wreck Entity
function DiscoveryRenderSystem:onLogRead(wreck)
    local log = wreck:get(require("Modules.Salvage.Components").WreckLog)
    if log and log.history then
        self.cards[#self.cards + 1] = { eyebrow = "LAST ENTRY", title = log.name, text = log.history.line }
    end
end

function DiscoveryRenderSystem:onExamined(e)
    local Discovery = require("Modules.Discovery.Components")
    local signal = e.entity and e.entity:get(Discovery.Signal)
    if not signal then
        -- One whose log a scan has read has had its card.
        local record = e.entity and e.entity:get(require("Modules.Sensors.Components").ScanRecord)
        if e.entity and not (record and record:getLevel() >= ScanReads.Full) then self:onLogRead(e.entity) end
        return
    end
    local holds = signal.holds or {}
    -- The credits have a line of their own under the log, which a long log doesn't cut.
    local note = (holds.credits or 0) > 0 and string.format("+%d cr", holds.credits) or nil
    self.cards[#self.cards + 1] = { eyebrow = "SIGNAL EXAMINED",
        title = nameOfEvent({ entity = e.entity, what = "signal" }), text = holds.log or "", note = note }
end

---@param counts table<string, integer> by kind of thing
local function bodiesIn(counts) return (counts.star or 0) + (counts.planet or 0) + (counts.moon or 0) end

---The system's things found of those the last scan counted: "Bodies 4 of 7 · Signals 1 of 3".
---@return string|nil
function DiscoveryRenderSystem:countsText()
    local scan = Knowledge.scan
    if not scan then return nil end
    local known = {}
    for _, thing in ipairs(DiscoverySystem.things) do
        if Knowledge:levelOf(thing.space, thing.key) >= Level.Located then
            known[thing.what] = (known[thing.what] or 0) + 1
        end
    end
    local c = scan.counts
    return string.format("Bodies %d of %d  ·  Stations %d of %d  ·  Signals %d of %d",
        bodiesIn(known), bodiesIn(c), known.station or 0, c.station or 0, known.signal or 0, c.signal or 0)
end

-- Marks ------------------------------------------------------------------------------------------------

-- One position reused for the rings' points.
local ringPoint
local function ring(toScreen, ctx, centre, radius, alpha)
    ringPoint = ringPoint or Position(0, 0, 0)
    local px, py
    for i = 0, RING_SEGMENTS do
        local a = i / RING_SEGMENTS * 2 * math.pi
        ringPoint.x, ringPoint.y, ringPoint.z = centre.x + radius * math.cos(a), centre.y, centre.z + radius * math.sin(a)
        local x, y = toScreen(ctx, ringPoint)
        if x and px and i % 2 == 1 then DrawEx.SimpleLine(px, py, x, y, color(SIGNAL, alpha), 1) end
        px, py = x, y
    end
end

---@class DiscoveryMark
---@field thing DiscoveryThing
---@field pos Position Where it is, or the middle of where it may be
---@field fuzz { r: number }|nil While only detected: the uncertainty's radius round `pos`
---@field level integer A `DiscoveryDefs.Level`

---The mark of `thing` while it shows: a detected thing's (where it may be), or a located signal's;
---nil otherwise.
---@param thing DiscoveryThing
---@return DiscoveryMark|nil
function DiscoveryRenderSystem.markOf(thing)
    local record = Knowledge:recordOf(thing.space, thing.key)
    local level = record and record.level or Level.Unknown
    local show = level == Level.Detected or (thing.what == "signal" and level >= Level.Located)
    local pos = show and DiscoveryThings.positionOf(thing)
    if not pos then return nil end
    local fuzz = level == Level.Detected and record.fuzz or nil
    if fuzz then pos = Position(pos.x + fuzz.x, pos.y + fuzz.y, pos.z + fuzz.z) end
    return { thing = thing, pos = pos, fuzz = fuzz, level = level }
end

---A mark's name as shown: "Unknown signal" while only detected.
---@param mark DiscoveryMark
---@return string
function DiscoveryRenderSystem.markText(mark)
    if mark.fuzz then return "Unknown signal" end
    local entity = mark.thing.entity
    return DiscoveryThings.shownName(entity, DiscoveryThings.fullName("signal", entity)) or "Signal"
end

-- The marks of the frame (`marks`), and the frame's time they are of.
local marksCache = { at = nil, list = {} }

---The marks that show now (`markOf`), while discovery is on: made once a frame, for the overlay and
---the map's picking.
---@return DiscoveryMark[]
function DiscoveryRenderSystem.marks()
    local now = Engine:getTime()
    if marksCache.at == now then return marksCache.list end
    local out = {}
    if Knowledge:enabled() then
        for _, thing in ipairs(DiscoverySystem.things) do
            local mark = DiscoveryRenderSystem.markOf(thing)
            if mark then out[#out + 1] = mark end
        end
    end
    marksCache.at, marksCache.list = now, out
    return out
end

---Draws each detected thing's ring and each located signal's mark through `toScreen(ctx, pos)`; one
---that `isSelected(ctx, thing)` holds for (the map's selection) is ringed.
---@param toScreen fun(ctx: any, pos: Position): number|nil, number|nil
---@param ctx any
---@param alpha number|nil
---@param isSelected (fun(ctx: any, thing: DiscoveryThing): boolean)|nil
---@param isNamed (fun(ctx: any, x: number, y: number, w: number, h: number): boolean)|nil Whether a name stands in a
---box of the screen: an unknown signal there goes without its label, unless it is selected or being resolved
function DiscoveryRenderSystem:drawMarks(toScreen, ctx, alpha, isSelected, isNamed)
    if not Knowledge:enabled() then return end
    alpha = alpha or 1
    local ship = PlayerManager:getShip()
    local here = ship and QueryKinds.positionOf(ship)
    local k = MapStyle.scale
    local resolving = DiscoverySystem:resolveState()
    for _, mark in ipairs(DiscoveryRenderSystem.marks()) do
        local thing, pos, fuzz = mark.thing, mark.pos, mark.fuzz
        local x, y = toScreen(ctx, pos)
        if x then
            local active = resolving and DiscoveryThings.same(resolving, thing)
            local selected = isSelected and isSelected(ctx, thing)
            local a = alpha * ((active or selected) and 1 or 0.75)
            if fuzz then ring(toScreen, ctx, pos, fuzz.r, 0.5 * a) end
            local h = 6 * k
            if fuzz then
                DrawEx.SimpleLine(x - h, y, x + h, y, color(SIGNAL, a), 1)
                DrawEx.SimpleLine(x, y - h, x, y + h, color(SIGNAL, a), 1)
            else
                DrawEx.SimpleTri(x, y - h, x + h, y, x - h, y, color(SIGNAL, a))
                DrawEx.SimpleTri(x - h, y, x + h, y, x, y + h, color(SIGNAL, a))
            end
            -- Selected on the map: a ring round the mark.
            if selected then DrawEx.Ring(x, y, 11 * k, color(SIGNAL, a), false) end
            local text = DiscoveryRenderSystem.markText(mark)
            -- A search area's label sits on its ring's edge, clear of whatever lies near its centre.
            local lx, ly = x, y
            if fuzz then
                local ex, ey = toScreen(ctx, Position(pos.x + fuzz.r, pos.y, pos.z))
                if ex and ex > x then lx, ly = ex, ey end
            end
            local hidden = fuzz and isNamed and not (active or selected)
                and isNamed(ctx, lx + 10 * k, ly - 14 * k, UNKNOWN_W * k, 26 * k)
            if not hidden then
                MapStyle.text(text, 11, lx + 10 * k, ly - 14 * k, 260 * k, 14 * k, C.Ink, a, F.Semibold)
            end
            if here and not hidden then
                MapStyle.text(UniverseScaleConfig:formatDistance(here:distance(pos)), 10, lx + 10 * k, ly, 260 * k,
                    12 * k, C.Ink3, a, F.Number)
            end
        end
    end
end

-- The strip --------------------------------------------------------------------------------------------

local function bar(x, y, w, h, f, a)
    DrawEx.SimpleRect(x, y, w, h, color(SIGNAL, 0.2 * a))
    DrawEx.SimpleRect(x, y, w * Math.Clamp(f, 0, 1), h, color(SIGNAL, a))
end

---Draws the strip at the bottom left of a `w` x `h` screen while it has news (`PanelNews`: another count, the
---scan ready again, another thing being surveyed), a scan charges or a signal is resolved, or with `hold`. A
---survey goes on by itself while the ship flies, so its progress alone doesn't keep the strip. Returns its box
---in window pixels (nil while it doesn't show). Where the box given lies over that corner (your ship's panel),
---the strip goes above it.
---@param w number
---@param h number
---@param hold boolean|nil
---@param left number|nil The box to keep off, in window pixels
---@param top number|nil
---@param right number|nil
---@param bottom number|nil
---@return number|nil x
---@return number|nil y
---@return number|nil width
---@return number|nil height
function DiscoveryRenderSystem:drawStrip(w, h, hold, left, top, right, bottom)
    if not Knowledge:enabled() then return end
    local charge, cooldown = DiscoverySystem:scanState()
    local thing, f, level = DiscoverySystem:surveyState()
    local what = "Surveying"
    if not thing then
        thing, f = DiscoverySystem:resolveState()
        what = "Resolving"
    elseif level == Level.Mapped then
        what = "Mapping"
    end
    local counts = self:countsText()
    local here = Atlas.here
    local surveyed = level and thing and (what .. (thing.entity and tostring(thing.entity.id) or thing.what)) or ""
    local says = table.concat({ tostring(here), counts or "", here and Atlas:countsOf(here) or 0,
        cooldown > 0 and "wait" or "ready", surveyed }, "|")
    local alpha = self.news:update(says, hold or charge ~= nil or (thing ~= nil and level == nil))
    if alpha <= 0 then return end
    MapStyle.setWindow(w, h)
    local k = MapStyle.scale
    local sw, sh = math.floor(380 * k), math.floor(98 * k)
    local x, y = math.floor(24 * k), h - sh - math.floor(120 * k)
    y = HudElement.keptOff(x, y, sw, sh, math.floor(8 * k), left, top, right, bottom)
    MapStyle.panel(x, y, sw, sh, 0.8 * alpha)
    DrawEx.SimpleRect(x + 1, y + 12 * k, 2, sh - 24 * k, color(SIGNAL, alpha))
    local ix, iw = x + 16 * k, sw - 30 * k
    local key = ControlsHelp.keysOf(ShipActions.SystemScan)
    local head = charge and "SCANNING" or cooldown > 0 and string.format("SCAN READY IN %.0f s", math.ceil(cooldown))
        or (key .. "  SYSTEM SCAN")
    MapStyle.text("EXPLORATION", 10, ix, y + 8 * k, iw, 14 * k, C.Ink3, alpha, F.Semibold)
    MapStyle.text(head, 10, ix, y + 8 * k, iw, 14 * k, SIGNAL, alpha, F.Number, 1)
    if charge then bar(ix, y + 24 * k, iw, 2 * k, charge, alpha) end
    MapStyle.text(MapStyle.fit(counts or "Scan to count the system's bodies and signals", F.Medium, 12, iw), 12, ix,
        y + 28 * k, iw, 16 * k, C.Ink2, alpha, F.Medium)
    if thing then
        local name = thing.entity and DiscoveryThings.shownName(thing.entity, DiscoveryThings.fullName(thing.what, thing.entity))
            -- A field's own name is known once it is surveyed.
            or thing.space == "field" and level == Level.Mapped and NamedPlaces.fieldName(thing.key)
            or DiscoveryThings.kindName(thing.what)
        MapStyle.text(MapStyle.fit(string.format("%s  %s", what, name or "Unknown signal"), F.Semibold, 11, iw), 11, ix,
            y + 48 * k, iw, 14 * k, C.Ink, alpha, F.Semibold)
        bar(ix, y + 64 * k, iw * 0.7, 3 * k, f, alpha)
    else
        MapStyle.text("Point at a signal to resolve it · fly close to survey", 11, ix, y + 50 * k, iw, 14 * k, C.Ink3, alpha,
            F.Italic)
    end
    self:drawProgressLine(ix, y + 74 * k, iw, alpha)
    return x, y, sw, sh
end

---The live system's exploration line: its atlas tag, the things known of all it holds and a bar.
---@param x number
---@param y number
---@param w number
---@param alpha number
function DiscoveryRenderSystem:drawProgressLine(x, y, w, alpha)
    local here = Atlas.here
    local tag = here and Atlas:tagOf(here)
    if not tag then return end
    local k = MapStyle.scale
    local known, total = Atlas:countsOf(here)
    local progress = Atlas:progressOf(here) or 0
    MapStyle.text(tag:upper(), 10, x, y, w, 14 * k, progress >= 0.999 and C.Gold or SIGNAL, alpha, F.Semibold)
    MapStyle.text(string.format("%d of %d known", known, total), 10, x, y, w, 14 * k, C.Ink3, alpha, F.Number, 1)
    bar(x, y + 16 * k, w, 2 * k, progress, 0.8 * alpha)
end

-- Cards ------------------------------------------------------------------------------------------------

---Draws the card on the screen, taking the next one when it is done.
---@param w number
---@param h number
function DiscoveryRenderSystem:drawCards(w, h)
    local now = Engine:getTime()
    local card = self.card
    if card and now - self.cardAt > card.seconds then card = nil end
    if not card and #self.cards > 0 then
        card = table.remove(self.cards, 1)
        self.cardAt = now
        ScreenEvents:report(MOMENTS[card.eyebrow] or "typing")
        MapStyle.setWindow(w, h)
        local room = (CARD_W - 32) * MapStyle.scale
        card.titleLines = MapStyle.wrap(card.title, F.Semibold, 17, room, TITLE_LINES)
        card.lines = MapStyle.wrap(card.text, F.Regular, CARD_TEXT, room, TEXT_LINES)
        if card.note then card.lines[#card.lines + 1] = card.note end
        card.seconds = CARD_S + math.max(0, #card.lines - 1) * LINE_S
    end
    self.card = card
    if not card then return end
    local age = now - self.cardAt
    local alpha = math.max(0, math.min(1, age / FADE_IN, (card.seconds - age) / FADE_OUT))
    MapStyle.setWindow(w, h)
    local k = MapStyle.scale
    local more = math.max(0, #card.titleLines - 1) * 21
    local cw = math.floor(CARD_W * k)
    local ch = math.floor((more + (#card.lines > 0 and 62 + #card.lines * LINE_H or 58)) * k)
    local x, y = math.floor((w - cw) * 0.5), h - ch - math.floor(200 * k)
    local first = card.eyebrow == "FIRST DISCOVERY"
    local accent = first and C.Gold or SIGNAL
    MapStyle.panel(x, y, cw, ch, 0.9 * alpha)
    DrawEx.SimpleRect(x + 1, y + 1, cw - 2, 2 * k, color(accent, alpha))
    MapStyle.text(card.eyebrow, 11, x, y + 10 * k, cw, 14 * k, accent, alpha, F.Semibold, 0.5)
    MapStyle.lines(card.titleLines, 17, x, y + 26 * k, cw, 21 * k, first and C.Gold or C.Ink, alpha, F.Semibold, 0.5)
    MapStyle.lines(card.lines, CARD_TEXT, x + 16 * k, y + (52 + more) * k, cw - 32 * k, LINE_H * k, C.Ink2, alpha,
        F.Regular, 0.5)
end

return DiscoveryRenderSystem()
