local DrawEx = require('UI.DrawEx')
local GalaxyMap = require('UI.GalaxyMap')
local Narrator = require('Shared.History.Narrator')
local NameCulture = require('Shared.History.NameCulture')

-- Design: doc/script/history.md

local FONT = 'Unageo-Medium'
local UNOWNED = { 0.36, 0.38, 0.44 }
local WAR = { 1.0, 0.28, 0.24, 0.95 }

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

---The ownership timelapse of a history (doc/script/history.md): the frames a `HistoryRecorder` kept,
---played over `seconds` whatever the history's length, on a `GalaxyMap` of the galaxy it ran on.
---Systems take their owner's colour, blended between frames so territories grow and shrink smoothly;
---a contested system (another faction holds nearly as much there) is ringed wide in its rival's colour;
---capitals are ringed and war fronts drawn red; the year, the leading faction's era, the largest
---factions and a ticker of the notable events go round the map. `skip` jumps to the present, which it
---holds for `holdSeconds` before it is `done` (a second `skip` ends it at once).
---@class HistoryTimelapse
local HistoryTimelapse = Class("HistoryTimelapse", function(self, graph, model, frames, annals, options)
    options = options or {}
    self.map = GalaxyMap(graph)
    self.graph, self.model, self.frames, self.annals = graph, model, frames, annals
    self.seconds = options.seconds or 30
    self.holdSeconds = options.holdSeconds or 3
    self.elapsed = 0
    self.done = false
end)

---@param dt number Real seconds
function HistoryTimelapse:update(dt)
    self.elapsed = self.elapsed + dt
    if self.elapsed >= self.seconds + self.holdSeconds then self.done = true end
end

---Jumps to the present; at the present, ends.
function HistoryTimelapse:skip()
    if self.elapsed >= self.seconds then self.done = true end
    self.elapsed = math.max(self.elapsed, self.seconds)
end

-- What skips it: a click, Space, Enter or Escape.
local SKIP = { Button.MouseLeft, Button.KeyboardSpace, Button.KeyboardEnter, Button.KeyboardEscape }

---Skips (`skip`) when a skip button (a click, Space, Enter or Escape) was pressed this frame.
function HistoryTimelapse:handleInput()
    for _, button in ipairs(SKIP) do
        if Input:isPressed(button) then
            self:skip()
            return
        end
    end
end

---The frame now and the next, and how far between them.
function HistoryTimelapse:position()
    local t = math.min(1, self.elapsed / self.seconds) * (#self.frames - 1)
    local k = math.floor(t) + 1
    local next = math.min(#self.frames, k + 1)
    return self.frames[k], self.frames[next], t - (k - 1)
end

---The notable events of the last `span` years up to the frame, newest first.
function HistoryTimelapse:recent(frame, span, count)
    local events, list = self.model.events, {}
    for i = frame.events, 1, -1 do
        local e = events[i]
        if e.year <= frame.year - span then break end
        if self.annals.notable[e.id] and e.kind ~= "succession" and e.kind ~= "discovery" then
            list[#list + 1] = e
            if #list >= count then break end
        end
    end
    return list
end

---The faction's era at the year (from the annals), or nil.
function HistoryTimelapse:eraOf(factionId, year)
    for _, era in ipairs(self.annals.eras[factionId] or {}) do
        if year >= era.from and year <= era.to then return era.name end
    end
end

---Draws the timelapse into the box.
function HistoryTimelapse:draw(x, y, w, h)
    local a, b, f = self:position()
    local model = self.model
    DrawEx.SimpleRect(x, y, w, h, Color(0.035, 0.045, 0.075, 1))
    local mapW = w * 0.72
    -- War fronts: links between two factions at war in the nearer frame.
    local frame = f < 0.5 and a or b
    local atWar = {}
    for _, key in ipairs(frame.wars) do atWar[key] = true end
    self.map:draw(x + 10, y + 70, mapW - 20, h - 90, {
        highlight = false,
        color = function(s)
            local oa, ob = a.owners[s.id], b.owners[s.id]
            local ra, ga, ba = UNOWNED[1], UNOWNED[2], UNOWNED[3]
            if oa ~= 0 then ra, ga, ba = factionColor(oa) end
            local rb, gb, bb = UNOWNED[1], UNOWNED[2], UNOWNED[3]
            if ob ~= 0 then rb, gb, bb = factionColor(ob) end
            return ra + (rb - ra) * f, ga + (gb - ga) * f, ba + (bb - ba) * f
        end,
        size = function(s) return 0.8 + math.min(frame.stations[s.id], 30) / 25 end,
        marker = function(s) return frame.capitals[s.id] and "capital" or nil end,
        -- A contested system: ringed in its rival's colour.
        ring = function(s)
            local rival = frame.contested and frame.contested[s.id] and frame.rivals[s.id] or 0
            if rival == 0 then return nil end
            local r, g, bb = factionColor(rival)
            return r, g, bb, 0.9
        end,
        linkColor = function(link)
            local oa, ob = frame.owners[link.a], frame.owners[link.b]
            if oa ~= 0 and ob ~= 0 and oa ~= ob and atWar[model.pairKey(oa, ob)] then
                return WAR[1], WAR[2], WAR[3], WAR[4]
            end
        end,
    })
    local contested = 0
    for _, c in ipairs(frame.contested or {}) do if c then contested = contested + 1 end end
    -- The largest factions now, their names over their territory and in the legend.
    local holdings = {}
    for i, o in ipairs(frame.owners) do
        if o ~= 0 then
            holdings[o] = holdings[o] or {}
            table.insert(holdings[o], i)
        end
    end
    local order = {}
    for id, list in pairs(holdings) do order[#order + 1] = { id = id, list = list } end
    table.sort(order, function(p, q) if #p.list ~= #q.list then return #p.list > #q.list end return p.id < q.id end)
    for i = 1, math.min(6, #order) do
        local entry = order[i]
        if #entry.list >= 3 then
            local cx, cy = 0, 0
            for _, id in ipairs(entry.list) do
                local sx, sy = self.map:screenOf(id)
                cx, cy = cx + sx, cy + sy
            end
            cx, cy = cx / #entry.list, cy / #entry.list
            local name = NameCulture.shortName(model.factions[entry.id].name)
            DrawEx.TextAdditive(FONT, name, 16, cx - 120, cy - 10, 240, 20, 1, 1, 1, 0.95, 0.5, 0.5)
        end
    end
    -- The year and the leading faction's era.
    DrawEx.TextAdditive(FONT, string.format("Year %d", frame.year), 40, x + 24, y + 14, 400, 50, 0.92, 0.94, 1, 1, 0, 0.5)
    local leader = order[1] and model.factions[order[1].id]
    local era = leader and self:eraOf(leader.id, frame.year)
    if era then
        DrawEx.TextAdditive(FONT, string.format("%s: %s", NameCulture.shortName(leader.name), era), 18, x + 260, y + 26, 700, 30,
            0.7, 0.75, 0.85, 1, 0, 0.5)
    end
    -- The legend.
    local lx, ly = x + mapW + 10, y + 80
    DrawEx.TextAdditive(FONT, "Largest factions", 20, lx, ly, 400, 26, 0.92, 0.94, 1, 1, 0, 0.5)
    ly = ly + 34
    for i = 1, math.min(10, #order) do
        local entry = order[i]
        local r, g, bb = factionColor(entry.id)
        DrawEx.SimpleRect(lx, ly + 5, 14, 14, Color(r, g, bb, 1))
        DrawEx.TextAdditive(FONT, string.format("%s (%d)", NameCulture.shortName(model.factions[entry.id].name), #entry.list), 15,
            lx + 22, ly, 360, 24, 0.9, 0.92, 0.96, 1, 0, 0.5)
        ly = ly + 24
    end
    -- What a wide ring means, and how many systems have one now.
    ly = ly + 8
    Imm.Shape(Shape.Ring, lx, ly + 3, 18, 18, Color(0.95, 0.85, 0.5, 0.9), 7)
    DrawEx.TextAdditive(FONT, string.format("Contested: %d systems", contested), 15, lx + 26, ly, 360, 24, 0.9, 0.92, 0.96, 1, 0, 0.5)
    -- The ticker.
    ly = math.max(ly + 40, y + h * 0.62)
    DrawEx.TextAdditive(FONT, "Recently", 20, lx, ly, 400, 26, 0.92, 0.94, 1, 1, 0, 0.5)
    ly = ly + 32
    -- Lines wrapped by words to the panel (about 0.55 of the size a character).
    local perLine = math.max(20, math.floor((w - mapW - 30) / (13 * 0.55)))
    for _, e in ipairs(self:recent(frame, 40, 5)) do
        local line = ""
        for word in Narrator.line(model, e):gmatch("%S+") do
            if #line + #word + 1 > perLine and #line > 0 then
                DrawEx.TextAdditive(FONT, line, 13, lx, ly, w - mapW - 20, 18, 0.7, 0.75, 0.85, 1, 0, 0)
                ly, line = ly + 17, word
            else
                line = #line > 0 and (line .. " " .. word) or word
            end
        end
        DrawEx.TextAdditive(FONT, line, 13, lx, ly, w - mapW - 20, 18, 0.7, 0.75, 0.85, 1, 0, 0)
        ly = ly + 26
        if ly > y + h - 40 then break end
    end
    if self.elapsed < self.seconds then
        DrawEx.TextAdditive(FONT, "click or press Space to skip", 13, x + w - 260, y + h - 26, 250, 20, 0.5, 0.55, 0.65, 1, 1, 0.5)
    end
end

HistoryTimelapse.factionColor = factionColor

-- A faction's colour, as the timelapse draws it: what else shows the history's factions uses it too.
HistoryTimelapse.factionColor = factionColor

return HistoryTimelapse
