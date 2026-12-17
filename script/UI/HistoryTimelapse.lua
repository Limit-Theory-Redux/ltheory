local DrawEx = require('UI.DrawEx')
local GalaxyMap = require('UI.GalaxyMap')
local MapStyle = require('Modules.Map.MapStyle')
local Narrator = require('Shared.History.Narrator')
local NameCulture = require('Shared.History.NameCulture')

-- Design: doc/script/history.md ("The timelapse")

local C, F = MapStyle.Color, MapStyle.Font
local SPACE = Color(0.039, 0.055, 0.075, 1)
-- A system nobody holds.
local UNOWNED = { 0.42, 0.47, 0.58 }
-- A link between two factions at war, pulsing.
local WAR = { 1.0, 0.3, 0.26 }
-- A link inside one faction's territory, in its colour.
local TERRITORY_ALPHA = 0.85
-- Radians a second the galaxy turns on its own, and radians a dragged pixel turns or tilts it.
local TURN = 0.05
local DRAG = 0.008
-- A drag shorter than this (pixels) is a click: it skips.
local CLICK_PX = 5
-- The move in on the start system once the present is reached: seconds, and how far.
local FOCUS_SECONDS, FOCUS_AMOUNT, FOCUS_ZOOM = 2.5, 0.6, 1.3
-- The panels' most rows.
local FACTIONS_MOST, CHRONICLE_MOST = 8, 6
-- The kinds of event the ticker tells before the annals pick the notable ones (`finish`).
local TOLD = { founding = true, charter = true, allegiance = true, warDeclared = true, treaty = true, conquest = true,
    schism = true, collapse = true, extinction = true, plague = true, coup = true }

---A faction's colour: hues spread by the golden ratio, the same as the presentation's maps.
---@param id integer
---@return number r, number g, number b
local function factionColor(id)
    local h = (id * 0.6180339887) % 1
    local s = 0.55 + 0.35 * ((id * 7) % 3) / 2
    local v = 0.92 - 0.18 * ((id * 5) % 2)
    local i = math.floor(h * 6)
    local f = h * 6 - i
    local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
    i = i % 6
    if i == 0 then return v, t, p elseif i == 1 then return q, v, p elseif i == 2 then return p, v, t
    elseif i == 3 then return p, q, v elseif i == 4 then return t, p, v end
    return v, p, q
end

local function smooth(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

---The ownership timelapse of a history (doc/script/history.md): the frames a `HistoryRecorder` kept,
---played over `seconds` whatever the history's length, on the galaxy turning in the map's look (haze,
---glowing dots). Systems take their owner's colour, blended between frames so territories grow and
---shrink smoothly; a territory's links take its colour, a contested system is ringed in its rival's,
---capitals are marked and war fronts pulse red. Over it, in the map's panels: the year and the leading
---faction's era over a timeline of the whole history, the largest factions, and the chronicle of the
---notable events.
---
---It plays while the history is still being made (`complete` false): the frames come into `frames` as
---they are taken, the model once it is made (`setModel`), and the annals with `finish`; it never plays
---past the last frame made. `skip` jumps to the present, which it holds for `holdSeconds` before it is
---`done`; a second `skip` there ends it at once. A `skip` while the history is still being made is
---remembered (`skipWanted`): it ends the moment the history is made, without playing it.
---@class HistoryTimelapse
local HistoryTimelapse = Class("HistoryTimelapse", function(self, graph, model, frames, annals, options)
    options = options or {}
    self.map = GalaxyMap(graph)
    self.graph, self.model, self.frames, self.annals = graph, model, frames or {}, annals
    self.seconds = options.seconds or 30
    self.holdSeconds = options.holdSeconds or 3
    self.complete = options.complete ~= false
    -- The frames the history will have.
    self.total = options.total or #self.frames
    self.elapsed = 0
    self.done = false
    self.yaw, self.tilt = 0.6, math.rad(40)
    -- Seconds since the present was reached, nil before.
    self.presentFor = nil
    -- A skip asked for before the history was made: it ends once it is.
    self.skipWanted = false
    -- Realms (`REALMS_KEY`): each system in the colour of its holder's realm (its liege's liege, and so
    -- on, as the frame records them), a sworn holder's ringed in its own; else each holder's own.
    self.realms = false
end)

-- The key that turns the realms on and off.
local REALMS_KEY = Button.KeyboardR

---Who a system's holder `owner` (0: none) counts as in the frame: itself, or with the realms on the head
---of its realm.
---@param frame table
---@param owner integer
---@return integer
function HistoryTimelapse:holder(frame, owner)
    if not self.realms or owner == 0 or not frame.lieges then return owner end
    local seen, id = {}, owner
    while frame.lieges[id] and not seen[id] do
        seen[id] = true
        id = frame.lieges[id]
    end
    return id
end

---The model, once the history made it.
---@param model CivModel
function HistoryTimelapse:setModel(model)
    self.model = model
end

---The history is made: its model and annals. It may now play to the present.
---@param model CivModel
---@param annals table|nil
function HistoryTimelapse:finish(model, annals)
    self.model, self.annals = model or self.model, annals
    self.total = #self.frames
    self.complete = true
end

---Frames from the first to the last the history will have.
function HistoryTimelapse:span()
    return math.max(1, math.max(self.total, #self.frames) - 1)
end

---The elapsed seconds the last frame made is at.
function HistoryTimelapse:madeUpTo()
    return math.max(0, #self.frames - 1) / self:span() * self.seconds
end

---Whether it shows the present: the history is made and played to its end.
function HistoryTimelapse:atPresent()
    return self.complete and self.elapsed >= self.seconds
end

---@param dt number Real seconds
function HistoryTimelapse:update(dt)
    self.elapsed = self.elapsed + dt
    if self.skipWanted and self.complete then
        self.elapsed, self.done = self.seconds, true
    end
    -- Never past the last frame made.
    if not self.complete then self.elapsed = math.min(self.elapsed, self:madeUpTo()) end
    if self:atPresent() then
        self.presentFor = (self.presentFor or 0) + dt
        if self.elapsed >= self.seconds + self.holdSeconds then self.done = true end
    end
    if not self.drag then self.yaw = self.yaw + dt * TURN end
end

---Jumps to the present; at the present, ends. While the history is still being made it jumps to the
---last frame made and ends once the history is (`skipWanted`).
function HistoryTimelapse:skip()
    if self:atPresent() then self.done = true end
    if not self.complete then self.skipWanted = true end
    self.elapsed = math.max(self.elapsed, self.complete and self.seconds or self:madeUpTo())
end

-- What skips it: Space, Enter or Escape (and a click, `handleInput`).
local SKIP = { Button.KeyboardSpace, Button.KeyboardEnter, Button.KeyboardEscape }

---A skip key pressed this frame skips (`skip`); the realms key turns the realms on and off; a drag turns
---and tilts the galaxy, and a click (a press let go without dragging) skips.
function HistoryTimelapse:handleInput()
    if Input:isPressed(REALMS_KEY) then self.realms = not self.realms end
    for _, button in ipairs(SKIP) do
        if Input:isPressed(button) then
            self:skip()
            return
        end
    end
    local mouse = Input:mouse()
    local p = mouse:position()
    if Input:isPressed(Button.MouseLeft) then
        self.drag = { x = p.x, y = p.y, moved = 0 }
    elseif self.drag then
        local drag = self.drag
        if mouse:isDown(MouseControl.Left) then
            local dx, dy = p.x - drag.x, p.y - drag.y
            drag.moved = drag.moved + math.abs(dx) + math.abs(dy)
            self.yaw = self.yaw + dx * DRAG
            self.tilt = math.max(0, math.min(math.pi / 2, self.tilt + dy * DRAG))
            drag.x, drag.y = p.x, p.y
        else
            self.drag = nil
            if drag.moved < CLICK_PX then self:skip() end
        end
    end
end

---The frame now and the next, and how far between them; nil before the first frame.
function HistoryTimelapse:position()
    local n = #self.frames
    if n == 0 then return nil end
    local t = math.min(1, self.elapsed / self.seconds) * self:span()
    t = math.min(t, n - 1)
    local k = math.floor(t) + 1
    local next = math.min(n, k + 1)
    return self.frames[k], self.frames[next], t - (k - 1)
end

---The notable events of the last `span` years up to the frame, newest first: the annals' notable
---ones, or before they are compiled, those of the kinds a chronicle tells.
function HistoryTimelapse:recent(frame, span, count)
    local events, list = self.model.events, {}
    local notable = self.annals and self.annals.notable
    for i = math.min(frame.events, #events), 1, -1 do
        local e = events[i]
        if e.year <= frame.year - span then break end
        local told
        if notable then told = notable[e.id] and e.kind ~= "succession" and e.kind ~= "discovery"
        else told = TOLD[e.kind] end
        if told then
            list[#list + 1] = e
            if #list >= count then break end
        end
    end
    return list
end

---The faction's era at the year (from the annals), or nil.
function HistoryTimelapse:eraOf(factionId, year)
    if not self.annals then return nil end
    for _, era in ipairs(self.annals.eras[factionId] or {}) do
        if year >= era.from and year <= era.to then return era.name end
    end
end

---The factions holding systems in the frame (with the realms on, the realms), the largest first:
---{ id, systems = { ids } } each.
---@param timelapse HistoryTimelapse
local function holdersOf(timelapse, frame)
    local holdings = {}
    for i, owner in ipairs(frame.owners) do
        local o = timelapse:holder(frame, owner)
        if o ~= 0 then
            holdings[o] = holdings[o] or {}
            table.insert(holdings[o], i)
        end
    end
    local order = {}
    for id, list in pairs(holdings) do order[#order + 1] = { id = id, systems = list } end
    table.sort(order, function(p, q)
        if #p.systems ~= #q.systems then return #p.systems > #q.systems end
        return p.id < q.id
    end)
    return order
end

local ink = Color(1, 1, 1, 1)
local outline, halo = Color(0, 0, 0, 0.85), Color(0, 0, 0, 0.55)

---Outlined text at (x, y) (its baseline), `ax` 0 left, 0.5 centred, 1 right.
local function outlined(text, face, size, x, y, r, g, b, a, ax)
    local font = Cache.Font(face, math.max(8, math.floor(size * MapStyle.scale + 0.5)))
    local w = font:getSize2(text).x
    ink.r, ink.g, ink.b, ink.a = r, g, b, a
    outline.a, halo.a = 0.85 * a, 0.55 * a
    font:drawOutlined(text, x - w * (ax or 0), y, ink, outline, halo)
end

---`text` broken into lines of at most `w` pixels at `size` in `face`.
local function wrap(text, face, size, w)
    local font = Cache.Font(face, math.max(8, math.floor(size * MapStyle.scale + 0.5)))
    local lines, line = {}, ""
    for word in text:gmatch("%S+") do
        local try = #line > 0 and (line .. " " .. word) or word
        if #line > 0 and font:getSize2(try).x > w then
            lines[#lines + 1] = line
            line = word
        else
            line = try
        end
    end
    if #line > 0 then lines[#lines + 1] = line end
    return lines
end

---The galaxy, coloured by the frames.
function HistoryTimelapse:drawGalaxy(x, y, w, h, a, b, f, frame, options)
    local model = self.model
    local atWar = {}
    for _, key in ipairs(frame.wars) do atWar[key] = true end
    local dotScale = math.max(1, h / 720)
    local pulse = 0.65 + 0.3 * math.sin(Engine:getTime() * 4)
    local focus = options.focus and self.presentFor and smooth(self.presentFor / FOCUS_SECONDS) or 0
    self.map:draw(x, y, w, h, {
        yaw = self.yaw,
        tilt = self.tilt,
        tiltFlat = true,
        fixedFit = true,
        points = "small",
        glow = true,
        haze = true,
        backdrop = true,
        highlight = false,
        focus = options.focus,
        focusAmount = FOCUS_AMOUNT * focus,
        zoom = 1 + (FOCUS_ZOOM - 1) * focus,
        color = function(s)
            local oa, ob = self:holder(a, a.owners[s.id]), self:holder(b, b.owners[s.id])
            local ra, ga, ba = UNOWNED[1], UNOWNED[2], UNOWNED[3]
            if oa ~= 0 then ra, ga, ba = factionColor(oa) end
            local rb, gb, bb = UNOWNED[1], UNOWNED[2], UNOWNED[3]
            if ob ~= 0 then rb, gb, bb = factionColor(ob) end
            return ra + (rb - ra) * f, ga + (gb - ga) * f, ba + (bb - ba) * f
        end,
        -- Larger for more stations.
        size = function(s) return dotScale * (0.85 + math.min(frame.stations[s.id] or 0, 30) / 24) end,
        -- A contested system: ringed in its rival's colour.
        -- With the realms on, a sworn holder's system: ringed in the holder's own colour.
        ring = function(s)
            local rival = frame.contested and frame.contested[s.id] and frame.rivals[s.id] or 0
            if rival == 0 then
                local owner = frame.owners[s.id]
                if owner == 0 or self:holder(frame, owner) == owner then return nil end
                local r, g, bb = factionColor(owner)
                return r, g, bb, 0.6
            end
            local r, g, bb = factionColor(rival)
            return r, g, bb, 0.85
        end,
        linkColor = function(link)
            local oa, ob = self:holder(frame, frame.owners[link.a]), self:holder(frame, frame.owners[link.b])
            if oa ~= 0 and ob ~= 0 and oa ~= ob and model and atWar[model.pairKey(oa, ob)] then
                return WAR[1], WAR[2], WAR[3], pulse
            end
            if oa ~= 0 and oa == ob then
                local r, g, bb = factionColor(oa)
                return r, g, bb, TERRITORY_ALPHA
            end
        end,
    })
end

---The capitals: a bright point ringed in its faction's colour.
function HistoryTimelapse:drawCapitals(frame, h)
    local k = math.max(1, h / 720)
    for id, capital in ipairs(frame.capitals) do
        local owner = frame.owners[id]
        -- With the realms on, only the realms' heads' capitals.
        if capital and owner ~= 0 and self:holder(frame, owner) == owner then
            local x, y = self.map:screenOf(id)
            if x then
                local r, g, b = factionColor(owner)
                local ring = 5.5 * k
                Imm.Shape(Shape.Ring, x - ring * 3, y - ring * 3, ring * 6, ring * 6, MapStyle.color({ r, g, b, 0.95 }), ring * 2.4)
                DrawEx.Circle(x, y, 1.8 * k, MapStyle.color({ 1, 1, 1, 1 }))
            end
        end
    end
end

---The largest factions' names over their territories.
function HistoryTimelapse:drawNames(order, w, h)
    local model = self.model
    for i = 1, math.min(6, #order) do
        local entry = order[i]
        if #entry.systems >= 4 then
            local cx, cy, n = 0, 0, 0
            for _, id in ipairs(entry.systems) do
                local sx, sy = self.map:screenOf(id)
                if sx then cx, cy, n = cx + sx, cy + sy, n + 1 end
            end
            if n > 0 then
                cx, cy = cx / n, cy / n
                if cx > 0 and cx < w and cy > 0 and cy < h then
                    local r, g, b = factionColor(entry.id)
                    outlined(NameCulture.shortName(model.factions[entry.id].name):upper(), F.Semibold, 14, cx, cy,
                        0.55 + 0.45 * r, 0.55 + 0.45 * g, 0.55 + 0.45 * b, 0.9, 0.5)
                end
            end
        end
    end
end

---The year, the era and the timeline, top centre.
function HistoryTimelapse:drawYear(x, w, frame, order)
    local k = MapStyle.scale
    local cx, top = x + w / 2, 30 * k
    outlined("THE HISTORY OF THE GALAXY", F.Semibold, 12, cx, top + 12 * k, C.Holo.r, C.Holo.g, C.Holo.b, 1, 0.5)
    outlined(string.format("YEAR %d", frame.year), F.Number, 40, cx, top + 54 * k, C.Ink.r, C.Ink.g, C.Ink.b, 1, 0.5)
    local leader = order[1] and self.model.factions[order[1].id]
    local era = leader and self:eraOf(leader.id, frame.year)
    if era then
        outlined(string.format("%s  ·  %s", NameCulture.shortName(leader.name), era), F.Regular, 15, cx, top + 80 * k,
            C.Ink2.r, C.Ink2.g, C.Ink2.b, 1, 0.5)
    end
    -- The timeline: the whole history, how much of it is made, and how much has played.
    local bw, by = math.min(560 * k, w * 0.4), top + 96 * k
    local bx = cx - bw / 2
    local span = self:span()
    local made = math.max(0, #self.frames - 1) / span
    local played = math.min(1, self.elapsed / self.seconds)
    DrawEx.SimpleRect(bx, by, bw, 2 * k, MapStyle.color(C.Line))
    DrawEx.SimpleRect(bx, by, bw * made, 2 * k, MapStyle.color(C.Ink3, 0.8))
    DrawEx.SimpleRect(bx, by, bw * played, 2 * k, MapStyle.color(C.Holo))
    DrawEx.SimpleRect(bx + bw * played - 1, by - 4 * k, 2, 10 * k, MapStyle.color(C.Cyan))
    local first, last = self.frames[1], self.frames[#self.frames]
    local endYear = first and (first.year + span * ((last.year - first.year) / math.max(1, #self.frames - 1))) or 0
    MapStyle.text(tostring(first and first.year or 0), 11, bx - 70 * k, by - 8 * k, 62 * k, 18 * k, C.Ink3, 1, F.Number, 1)
    MapStyle.text(tostring(math.floor(endYear + 0.5)), 11, bx + bw + 8 * k, by - 8 * k, 80 * k, 18 * k, C.Ink3, 1, F.Number, 0)
    if not self.complete then
        MapStyle.text("Writing the history", 11, bx, by + 6 * k, bw, 18 * k, C.Ink3, 1, F.Regular, 0.5)
    end
end

---The largest factions, top left.
function HistoryTimelapse:drawFactions(frame, order)
    local k = MapStyle.scale
    local px, py, pw = 28 * k, 28 * k, 300 * k
    local rowH = 22 * k
    local shown = math.min(FACTIONS_MOST, #order)
    local contested = 0
    for _, c in ipairs(frame.contested or {}) do if c then contested = contested + 1 end end
    local held = 0
    for _, o in ipairs(frame.owners) do if o ~= 0 then held = held + 1 end end
    local ph = 34 * k + 12 * k + shown * rowH + 10 * k + 2 * rowH + 10 * k
    MapStyle.panel(px, py, pw, ph, 0.88)
    local ly = MapStyle.head(px, py, pw - 14 * k, self.realms and "Realms" or "Factions",
        string.format("%d of %d systems held", held, #frame.owners), C.Cyan)
    local ix, iw = px + 14 * k, pw - 28 * k
    for i = 1, shown do
        local entry = order[i]
        local r, g, b = factionColor(entry.id)
        DrawEx.SimpleRect(ix, ly + rowH / 2 - 4 * k, 8 * k, 8 * k, MapStyle.color({ r, g, b }))
        local name = NameCulture.shortName(self.model.factions[entry.id].name)
        MapStyle.text(name, 13, ix + 16 * k, ly, iw * 0.75, rowH, C.Ink2, 1, F.Regular)
        MapStyle.text(tostring(#entry.systems), 13, ix, ly, iw, rowH, C.Ink, 1, F.Number, 1)
        ly = ly + rowH
    end
    ly = ly + 4 * k
    DrawEx.SimpleRect(px + 1, ly, pw - 2, 1, MapStyle.color(C.Line))
    ly = ly + 6 * k
    MapStyle.row(ix, ly, iw, rowH, "Contested systems", tostring(contested), contested > 0 and C.Warn or nil)
    ly = ly + rowH
    MapStyle.row(ix, ly, iw, rowH, "Wars", tostring(#frame.wars), #frame.wars > 0 and C.DownInk or nil)
end

---The notable events of the last decades, top right, newest first.
function HistoryTimelapse:drawChronicle(x, w, frame)
    local k = MapStyle.scale
    local pw = 380 * k
    local px, py = x + w - 28 * k - pw, 28 * k
    local textW = pw - 28 * k - 54 * k
    local entries, lines = {}, 0
    for _, e in ipairs(self:recent(frame, 60, CHRONICLE_MOST)) do
        local text = Narrator.line(self.model, e):gsub("^Year %d+: ", "")
        local wrapped = wrap(text, F.Regular, 13, textW)
        entries[#entries + 1] = { year = e.year, lines = wrapped }
        lines = lines + #wrapped
    end
    local lineH = 17 * k
    local ph = 34 * k + 12 * k + math.max(1, lines) * lineH + #entries * 8 * k + 6 * k
    MapStyle.panel(px, py, pw, ph, 0.88)
    local ly = MapStyle.head(px, py, pw - 14 * k, "Chronicle", "the last sixty years", C.Cyan)
    local ix = px + 14 * k
    if #entries == 0 then
        MapStyle.text("Quiet years", 13, ix, ly, pw - 28 * k, lineH, C.Ink3, 1, F.Italic)
    end
    for i, entry in ipairs(entries) do
        local fade = 1 - 0.45 * (i - 1) / math.max(1, CHRONICLE_MOST - 1)
        MapStyle.text(tostring(entry.year), 13, ix, ly, 48 * k, lineH, C.Holo, fade, F.Number)
        for _, line in ipairs(entry.lines) do
            MapStyle.text(line, 13, ix + 54 * k, ly, textW, lineH, C.Ink2, fade, F.Regular)
            ly = ly + lineH
        end
        ly = ly + 8 * k
    end
end

---What the key does now, bottom right: skip (once the history is made, while it is being made), or
---begin. `hint` replaces the text.
function HistoryTimelapse:drawHint(x, y, w, h, hint)
    local k = MapStyle.scale
    local text = hint or self:hintText()
    local kw, kh = 64 * k, 24 * k
    local tx = x + w - 28 * k
    local ty = y + h - 28 * k - kh
    local font = Cache.Font(F.Medium, math.floor(13 * k + 0.5))
    local tw = font:getSize2(text).x
    MapStyle.text(text, 13, tx - tw, ty, tw, kh, C.Ink2, 1, F.Medium, 1)
    local kx = tx - tw - 10 * k - kw
    DrawEx.SimpleBorder(1, kx, ty, kw, kh, MapStyle.color(C.Line2))
    MapStyle.text("SPACE", 11, kx, ty, kw, kh, C.Ink, 1, F.Number, 0.5)
end

---What the skip key does now, or what it already did.
---@return string
function HistoryTimelapse:hintText()
    if self.done or self.skipWanted then return "Skipping: starting once the history is made" end
    if self:atPresent() then return "Begin" end
    return self.complete and "Skip to the present" or "Skip (starts once the history is made)"
end

---Draws the timelapse into the box. `options`: `focus`, a system moved in on once the present is
---reached; `chrome` false draws only the galaxy; `hint`, the key's text in place of its own (false:
---none, for a caller that draws it over its own layers with `drawHint`).
---@param x number
---@param y number
---@param w number
---@param h number
---@param options { focus: integer|nil, chrome: boolean|nil, hint: string|nil }|nil
function HistoryTimelapse:draw(x, y, w, h, options)
    options = options or {}
    MapStyle.setWindow(w, h)
    DrawEx.SimpleRect(x, y, w, h, SPACE)
    local a, b, f = self:position()
    if not a or not self.model then
        -- Before the first frame: the galaxy as it is, waiting for its history.
        self.map:draw(x, y, w, h, { yaw = self.yaw, tilt = self.tilt, tiltFlat = true, fixedFit = true,
            points = "small", glow = true, haze = true, backdrop = true, highlight = false, tintLinks = true })
        return
    end
    local frame = f < 0.5 and a or b
    self:drawGalaxy(x, y, w, h, a, b, f, frame, options)
    self:drawCapitals(frame, h)
    local order = holdersOf(self, frame)
    self:drawNames(order, w, h)
    if options.chrome == false then return end
    self:drawYear(x, w, frame, order)
    self:drawFactions(frame, order)
    self:drawChronicle(x, w, frame)
    if options.hint ~= false then self:drawHint(x, y, w, h, options.hint) end
    self:drawRealmsKey(x, y, w, h)
end

---The realms key's hint, over the skip key's.
function HistoryTimelapse:drawRealmsKey(x, y, w, h)
    local k = MapStyle.scale
    local text = self.realms and "Show each faction alone" or "Show realms: lieges with the factions sworn to them"
    local kw, kh = 64 * k, 24 * k
    local tx, ty = x + w - 28 * k, y + h - 28 * k - 2 * kh - 10 * k
    local font = Cache.Font(F.Medium, math.floor(13 * k + 0.5))
    local tw = font:getSize2(text).x
    MapStyle.text(text, 13, tx - tw, ty, tw, kh, C.Ink2, 1, F.Medium, 1)
    local kx = tx - tw - 10 * k - kw
    DrawEx.SimpleBorder(1, kx, ty, kw, kh, MapStyle.color(C.Line2))
    MapStyle.text("R", 11, kx, ty, kw, kh, C.Ink, 1, F.Number, 0.5)
end

-- A faction's colour, as the timelapse draws it: what else shows the history's factions uses it too.
HistoryTimelapse.factionColor = factionColor

return HistoryTimelapse
