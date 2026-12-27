local DrawEx = require("UI.DrawEx")
local ScreenProjection = require("Shared.Helpers.ScreenProjection")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local MapStyle = require("Modules.Map.MapStyle")
local PhotoAdvice = require("Modules.Cameras.Managers.PhotoAdvice")
local PhotoJudge = require("Modules.Cameras.Managers.PhotoJudge")
local PhotoModeSystem = require("Modules.Cameras.Systems.PhotoModeSystem")
local PhotoScene = require("Modules.Cameras.Managers.PhotoScene")

-- Design: doc/script/missions.md

---Draws a photo commission over photo mode's picture, immediately (Imm), in the mission tracker's style
---(`MapStyle`). At the top left a card: what is asked and by whom, the list of what the picture needs with what
---it has, the one thing to do next, what a picture taken now pays and the one held to hand in. On the picture a
---ring round the subject, green once a picture would pass, an arrow on the screen's edge while it is off
---the screen, and an arrow to its sunlit side while it shows its dark one. What it says is read 4 times a second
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
-- least radius, the arrow's place from the window's edge and from the card and the panel, and an arrow head's
-- length and half its width.
local W, MARGIN, PAD, ROW, LEAST_RING, EDGE = 360, 24, 16, 20, 14, 36
local HEAD_LONG, HEAD_HALF = 34, 20
local TITLE_LINES, STEP_LINES, RESULT_LINES = 2, 3, 6
-- Over how the last picture did: what became of its file (`PhotoModeSystem.verdictFile`)
local LAST = {
    saving = "LAST PICTURE: SAVING THE FILE",
    saved = "LAST PICTURE: FILE SAVED",
    failed = "LAST PICTURE: FILE COULD NOT BE SAVED",
    none = "LAST PICTURE: FOR THE CONTRACT, NO FILE",
    full = "LAST PICTURE: NO ROOM FOR A FILE",
}
-- The sunlit side's arrow is drawn while the sun is this share of the ring's radius off its middle.
local SIDEWAYS = 0.15
-- Under the marks: a ring, an arrow or a text in any colour then reads on a bright sky too.
local DARK = Color(0.02, 0.03, 0.05, 1)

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

---Outlined text, centred at (`x`, `y`): readable on a bright sky and on a dark one.
local function caption(text, face, size, x, y, color, ax)
    -- The baseline lies about a third of the size under the middle.
    MapStyle.outlined(text, face, size, x, y + 0.35 * size * MapStyle.scale, color.r, color.g, color.b, 1, ax or 0.5)
end

---An arrow head with a dark edge, its tip at (`x`, `y`), pointing along the unit direction (`dx`, `dy`).
local function arrowHead(x, y, dx, dy, color)
    local k = MapStyle.scale
    local function head(tip, long, half, c)
        local tx, ty = x + dx * tip, y + dy * tip
        local bx, by = tx - dx * long, ty - dy * long
        DrawEx.SimpleTri(tx, ty, bx - dy * half, by + dx * half, bx + dy * half, by - dx * half, c)
    end
    head(8 * k, (HEAD_LONG + 12) * k, (HEAD_HALF + 6) * k, MapStyle.color(DARK, 0.8))
    head(0, HEAD_LONG * k, HEAD_HALF * k, MapStyle.color(color))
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
    local from, to = r + 10 * k, r + 64 * k
    local x1, y1 = ring.x + dx * from, ring.y + dy * from
    local x2, y2 = ring.x + dx * (to - HEAD_LONG * k), ring.y + dy * (to - HEAD_LONG * k)
    DrawEx.SimpleLine(x1, y1, x2, y2, MapStyle.color(DARK, 0.8), 9 * k)
    arrowHead(ring.x + dx * to, ring.y + dy * to, dx, dy, C.Gold)
    DrawEx.SimpleLine(x1, y1, x2, y2, MapStyle.color(C.Gold), 4 * k)
    caption("SUNLIT SIDE", F.Semibold, 13, ring.x + dx * (to + 56 * k), ring.y + dy * (to + 22 * k), C.Gold)
end

---The arrow on the screen's edge that points to a subject off the screen, its name and distance on the inner side.
local function drawPointer(x, y, angle, name, distance)
    local k = MapStyle.scale
    local dx, dy = math.cos(angle), math.sin(angle)
    arrowHead(x, y, dx, dy, C.Mission)
    -- Beside the arrow at the left and right edge, over or under it at the others.
    local side = math.abs(dx) > 0.5
    local ax = side and (dx < 0 and 0 or 1) or 0.5
    local tx = x - dx * (side and HEAD_LONG + 18 or 0) * k
    local ty = y - dy * (side and 0 or HEAD_LONG + 26) * k
    caption(name, F.Semibold, 15, tx, ty - 9 * k, C.Ink, ax)
    caption(distance, F.Number, 14, tx, ty + 10 * k, C.Ink, ax)
end

---Where an arrow on the screen's edge is moved to when it would be under a box there: beside it, to the middle.
local function clearOf(box, x, y, w, gap)
    if not box or y < box.y - gap or y > box.y + box.h + gap then return x end
    if x < box.x - gap or x > box.x + box.w + gap then return x end
    return box.x + box.w * 0.5 < w * 0.5 and box.x + box.w + gap or box.x - gap
end

---The ring round the subject with its distance, or the arrow that points to it.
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
        -- Its dark edge, inside and outside.
        DrawEx.Ring(ring.x, ring.y, r - 2 * k, MapStyle.color(DARK), false)
        DrawEx.Ring(ring.x, ring.y, r + 2 * k, MapStyle.color(DARK), false)
        DrawEx.Ring(ring.x, ring.y, r, MapStyle.color(color), false)
        if aim.verdict.problem == "light" and aim.verdict.sunward and not aim.verdict.eclipsed then
            drawSunward(view, aim, middle, ring, r)
        end
        -- Under the ring, or at the bottom of the screen for one that goes past it.
        local x = Math.Clamp(ring.x, 60 * k, w - 60 * k)
        caption(distance, F.Number, 14, x, math.min(ring.y + r + 18 * k, view.proj.h - 16 * k), C.Ink)
        return
    end
    local x, y = ScreenProjection.toScreen(view.proj, middle)
    if x and ScreenProjection.inViewport(view.proj, x, y, -EDGE * k) then
        -- On the screen but cut off by the picture's own frame.
        caption("+", F.Semibold, 20, x, y, color)
        caption(distance, F.Number, 14, x, y + 18 * k, C.Ink)
        return
    end
    local ex, ey, angle = ScreenProjection.edgeOf(view.proj, middle, EDGE * k)
    ex = clearOf(self.box, ex, ey, w, EDGE * k)
    ex = clearOf(PhotoModeSystem.panelRect, ex, ey, w, EDGE * k)
    drawPointer(ex, ey, angle, aim.subject, distance)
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
            lines(LAST[PhotoModeSystem.verdictFile], F.Semibold, 10, 16, C.Holo, 1)
        end
        lines(result, F.Medium, 12, 18, C.Gold, RESULT_LINES)
    end
    height = math.floor(height + 12 * k)

    MapStyle.panel(x, y, cw, height, 0.85)
    DrawEx.SimpleRect(x + 1, y + 14 * k, 2, height - 28 * k, MapStyle.color(C.Holo))
    local heading = aim and "PHOTO CONTRACT" or LAST[PhotoModeSystem.verdictFile]
    MapStyle.text(heading, 10, ix, y + 8 * k, iw, 14 * k, C.Holo, 1, F.Semibold)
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
