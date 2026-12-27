local DrawEx = require("UI.DrawEx")
local ScreenProjection = require("Shared.Helpers.ScreenProjection")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local MapStyle = require("Modules.Map.MapStyle")
local MissionRenderSystem = require("Modules.UI.Systems.MissionRenderSystem")
local PhotoAdvice = require("Modules.Cameras.Managers.PhotoAdvice")
local PhotoJudge = require("Modules.Cameras.Managers.PhotoJudge")
local PhotoModeSystem = require("Modules.Cameras.Systems.PhotoModeSystem")
local PhotoScene = require("Modules.Cameras.Managers.PhotoScene")

-- Design: doc/script/missions.md

---Draws a photo commission over photo mode's picture, immediately (Imm), in the mission tracker's style
---(`MapStyle`). At the top left a card: what is asked and by whom, the list of what the picture needs with what
---it has, the one thing to do next, what a picture taken now pays and the one held to hand in. On the picture a
---ring round the subject, green once a picture would pass, a flag on the screen's edge while it is off the
---screen, and an arrow to its sunlit side while it shows its dark one. What it says is read 4 times a second
---(`PhotoModeSystem.aim`); the ring is placed anew each frame, so it keeps to its subject as the camera moves.
---With the panel hidden all of it is, but for how the last picture did.
---@class PhotoContractRenderSystem
local PhotoContractRenderSystem = Class("PhotoContractRenderSystem", function(self)
    ---@type { x: number, y: number, w: number, h: number }|nil The card's place in the last frame, in window pixels
    self.box = nil
    ---@type { x: number, y: number, r: number }|nil The ring as drawn in the last frame
    self.ring = nil
end)

local C, F = MapStyle.Color, MapStyle.Font

-- Design pixels: the card's width, its place from the window's corner, its padding, a check's line, a ring's
-- least radius, and the flag's place from the window's edge and from the card and the panel.
local W, MARGIN, PAD, ROW, LEAST_RING, EDGE = 360, 24, 16, 20, 14, 36
local TITLE_LINES, STEP_LINES, RESULT_LINES = 2, 3, 6
-- The sunlit side's arrow is drawn while the sun is this share of the ring's radius off its middle.
local SIDEWAYS = 0.15

---The subject's middle: the ships' for a battle.
---@param subject PhotoSubject
---@return Position
local function middleOf(subject)
    if subject.shape ~= "ships" then
        return Position(subject.sphere.x, subject.sphere.y, subject.sphere.z)
    end
    local x, y, z, n = 0, 0, 0, #subject.ships
    for _, s in ipairs(subject.ships) do x, y, z = x + s.x, y + s.y, z + s.z end
    return Position(x / n, y / n, z / n)
end

---An arrow from the ring towards the subject's sunlit side.
local function drawSunward(view, aim, middle, ring, r)
    local d, s = aim.verdict.sunward, aim.verdict.subject.sphere
    local x, y = ScreenProjection.toScreen(view.proj,
        Position(middle.x + d.x * s.radius, middle.y + d.y * s.radius, middle.z + d.z * s.radius))
    if not x then return end
    local dx, dy = x - ring.x, y - ring.y
    local length = math.sqrt(dx * dx + dy * dy)
    if length < SIDEWAYS * ring.r then return end
    dx, dy = dx / length, dy / length
    local k = MapStyle.scale
    local from, to, half = r + 6 * k, r + 38 * k, 6 * k
    local color = MapStyle.color(C.Gold)
    local tx, ty = ring.x + dx * to, ring.y + dy * to
    DrawEx.SimpleLine(ring.x + dx * from, ring.y + dy * from, tx, ty, color, math.max(1, 2 * k))
    DrawEx.SimpleTri(tx + dx * 2 * half, ty + dy * 2 * half, tx - dy * half, ty + dx * half,
        tx + dy * half, ty - dx * half, color)
    MapStyle.text("SUNLIT SIDE", 10, tx + dx * 30 * k - 60 * k, ty + dy * 26 * k - 8 * k, 120 * k, 16 * k, C.Gold, 1,
        F.Semibold, 0.5)
end

---Where a flag on the screen's edge is moved to when it would be under a box there: beside it, to the middle.
local function clearOf(box, x, y, w, gap)
    if not box or y < box.y - gap or y > box.y + box.h + gap then return x end
    if x < box.x - gap or x > box.x + box.w + gap then return x end
    return box.x + box.w * 0.5 < w * 0.5 and box.x + box.w + gap or box.x - gap
end

---The ring round the subject with its distance, or the flag that points to it.
function PhotoContractRenderSystem:drawSubject(aim, w)
    local subject = aim.verdict.subject
    if not subject or aim.verdict.problem == "inside" then return end
    local view = PhotoScene.view()
    PhotoScene.follow(subject, aim.def, aim.entity)
    local ring, middle = PhotoJudge.ringOf(view, subject), middleOf(subject)
    self.ring = ring
    local color, k = aim.verdict.ok and C.UpInk or C.Mission, MapStyle.scale
    local distance = UniverseScaleConfig:formatDistance(view.eye:distance(middle))
    if ring then
        local r = math.max(ring.r, LEAST_RING * k)
        DrawEx.Ring(ring.x, ring.y, r, MapStyle.color(color), false)
        if aim.verdict.problem == "light" and aim.verdict.sunward and not aim.verdict.eclipsed then
            drawSunward(view, aim, middle, ring, r)
        end
        -- Under the ring, or at the bottom of the screen for one that goes past it.
        local tw = 320 * k
        local x = Math.Clamp(ring.x - tw * 0.5, 0, w - tw)
        local y = math.min(ring.y + r + 6 * k, view.proj.h - 24 * k)
        MapStyle.text(distance, 12, x, y, tw, 16 * k, color, 1, F.Number, 0.5)
        return
    end
    local x, y = ScreenProjection.toScreen(view.proj, middle)
    if x and ScreenProjection.inViewport(view.proj, x, y, -EDGE * k) then
        -- On the screen but cut off by the picture's own frame.
        MapStyle.text("+", 16, x - 10 * k, y - 10 * k, 20 * k, 20 * k, color, 1, F.Semibold, 0.5)
        MapStyle.text(distance, 12, x - 160 * k, y + 10 * k, 320 * k, 16 * k, color, 1, F.Number, 0.5)
        return
    end
    local ex, ey, angle = ScreenProjection.edgeOf(view.proj, middle, EDGE * k)
    ex = clearOf(self.box, ex, ey, w, EDGE * k)
    ex = clearOf(PhotoModeSystem.panelRect, ex, ey, w, EDGE * k)
    MissionRenderSystem.drawFlag(ex, ey, angle, distance, color)
end

---A check's box: a tick once it holds, an empty box in the warning colour while it does not, dim while it can't
---be told.
local function drawTick(x, y, ok)
    local k = MapStyle.scale
    local s = 11 * k
    if ok then
        local color, width = MapStyle.color(C.UpInk), math.max(1, 2 * k)
        DrawEx.SimpleLine(x + 1 * k, y + 6 * k, x + 4 * k, y + 10 * k, color, width)
        DrawEx.SimpleLine(x + 4 * k, y + 10 * k, x + 11 * k, y + 1 * k, color, width)
    else
        DrawEx.SimpleBorder(1, x, y, s, s, MapStyle.color(ok == nil and C.Ink3 or C.Warn))
    end
end

---The card. Its parts are measured first, then drawn one under the other.
---@param aim PhotoAim|nil nil: how the last picture did, alone
---@param result string|nil
function PhotoContractRenderSystem:drawCard(aim, result)
    local k = MapStyle.scale
    local x, y, cw = math.floor(MARGIN * k), math.floor(MARGIN * k), math.floor(W * k)
    local ix, iw = x + PAD * k, cw - 2 * PAD * k
    local parts, height = {}, 28 * k
    ---@param size number Its height in design pixels
    ---@param draw fun(y: number)
    local function part(size, draw)
        parts[#parts + 1] = { h = size * k, draw = draw }
        height = height + size * k
    end
    ---@param color Color
    local function lines(text, face, size, high, color, most)
        local broken = MapStyle.wrap(text, face, size, iw, most)
        part(#broken * high, function(ly)
            MapStyle.lines(broken, size, ix, ly, iw, high * k, color, 1, face)
        end)
    end
    local function gap(size) part(size, function() end) end

    if aim then
        lines(aim.subject, F.Semibold, 16, 20, C.Ink, TITLE_LINES)
        lines("For " .. aim.client, F.Regular, 12, 18, C.Ink3, 1)
        gap(8)
        for _, row in ipairs(PhotoAdvice.rows(aim.verdict)) do
            part(ROW, function(ly)
                drawTick(ix, ly + 4 * k, row.ok)
                local color = row.ok and C.Ink2 or row.ok == false and C.Ink or C.Ink3
                MapStyle.text(row.label, 13, ix + 20 * k, ly, iw - 20 * k, ROW * k, color, 1, F.Medium)
                if row.value then
                    MapStyle.text(row.value, 12, ix, ly, iw, ROW * k, row.ok and C.Ink2 or C.Warn, 1, F.Number, 1)
                end
            end)
        end
        gap(8)
        local ready = aim.verdict.ok
        part(0, function(ly)
            DrawEx.SimpleRect(ix - 10 * k, ly + 2 * k, 3 * k, 16 * k, MapStyle.color(ready and C.UpInk or C.Mission))
        end)
        lines(PhotoAdvice.step(aim), F.Medium, 14, 20, ready and C.UpInk or C.Ink, STEP_LINES)
        local better = PhotoAdvice.better(aim)
        if better then lines(better, F.Regular, 12, 18, C.Ink2, 1) end
        gap(6)
        -- What it pays, of what a perfect one does, with a mark at the picture held.
        part(28, function(ly)
            MapStyle.text(ready and string.format("Pays now, at %.0f%%", aim.verdict.score * 100) or "Pays up to", 12, ix, ly, iw, 18 * k, C.Ink2, 1, F.Regular)
            MapStyle.text(ready and string.format("%d / %d", aim.pay, aim.most) or tostring(aim.most), 12, ix, ly, iw,
                18 * k, C.Gold, 1, F.Number, 1)
            local by, most = ly + 21 * k, math.max(1, aim.most)
            DrawEx.SimpleRect(ix, by, iw, 3 * k, MapStyle.color(C.HoloDim))
            DrawEx.SimpleRect(ix, by, iw * aim.pay / most, 3 * k, MapStyle.color(C.Gold))
            if aim.kept then
                DrawEx.SimpleRect(ix + iw * aim.kept.pay / most - k, by - 3 * k, 2 * k, 9 * k, MapStyle.color(C.Ink))
            end
        end)
        if aim.kept then
            gap(4)
            -- What it pays, once the last picture's line does not say it.
            local pays = result and "" or string.format("Your picture pays %d. ", aim.kept.pay)
            lines(pays .. "Dock at the client to hand it in. A better one replaces it.", F.Regular, 12, 18, C.Ink, 2)
        end
    end
    if result then
        if aim then
            gap(6)
            part(8, function(ly) DrawEx.SimpleRect(ix, ly, iw, 1, MapStyle.color(C.Line)) end)
        end
        lines(result, F.Medium, 12, 18, C.Gold, RESULT_LINES)
    end
    height = math.floor(height + 12 * k)

    MapStyle.panel(x, y, cw, height, 0.85)
    DrawEx.SimpleRect(x + 1, y + 14 * k, 2, height - 28 * k, MapStyle.color(C.Holo))
    MapStyle.text(aim and "PHOTO CONTRACT" or "LAST PICTURE", 10, ix, y + 8 * k, iw, 14 * k, C.Holo, 1, F.Semibold)
    if aim and aim.other then
        MapStyle.text("NOT THE TRACKED MISSION", 10, ix, y + 8 * k, iw, 14 * k, C.Ink3, 1, F.Semibold, 1)
    end
    local ly = y + 28 * k
    for _, p in ipairs(parts) do
        p.draw(ly)
        ly = ly + p.h
    end
    self.box = { x = x, y = y, w = cw, h = height }
end

---@param w number The window's size
---@param h number
function PhotoContractRenderSystem:draw(w, h)
    local aim = PhotoModeSystem.panelShown and PhotoModeSystem.aim or nil
    local result = PhotoModeSystem:currentVerdict()
    self.ring = nil
    if not aim and not result then
        self.box = nil
        return
    end
    MapStyle.setWindow(w, h)
    if aim then self:drawSubject(aim, w) end
    self:drawCard(aim, result)
end

return PhotoContractRenderSystem()
