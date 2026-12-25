local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local VectorLogo = require("UI.VectorLogo")

-- The mark while it is drawn: its radius over the window's height, on a window at least so many times as
-- wide as it is high (a narrower one goes by its width).
local MARK_RADIUS, NARROWEST = 0.24, 1.5
-- The whole logo: the name's width, as shares of the window's width and height (the smaller), and the
-- mark's place over it, as in the logo's picture: shares of the name's width.
local NAME_WIDTH, NAME_WIDTH_BY_HEIGHT = 0.56, 0.996
local LOGO_HEIGHT, MARK_SHARE, NAME_TOP = 610 / 1240, 300 / 1240, 363 / 1240
-- Half the mark's width, in its own units.
local MARK_HALF = 390
-- The menu's picture of the name (`MenuStyle.logo`): where the name's drawing lies in it, pixels.
local IMAGE_WIDTH, IMAGE_SCALE, IMAGE_X, IMAGE_Y = 1240, 6.067, -0.27, -13.64
-- The orbit's tapering tip, and where the small body lights up before it (radians).
local TIP, SMALL_FROM, SMALL_TO = 0.6, 0.8, 0.25
-- The order the name's letters come in, and the seconds between two and that one takes.
local ORDER = { 6, 2, 9, 4, 11, 1, 7, 3, 10, 5, 8 }
local LETTER_EVERY, LETTER_SECONDS = 0.07, 0.6
local REDUX_EVERY, REDUX_SECONDS = 0.06, 0.45
local ARC_EVERY, ARC_SECONDS = 0.09, 0.4
local BODY_SECONDS = 0.55
-- How much larger than itself an arc and a letter come in.
local ARC_FROM, LETTER_FROM = 1.35, 1.12

local min, max, pi = math.min, math.max, math.pi

---0 before `from`, 1 after `to`, smooth between.
local function ease(at, from, to)
    local u = max(0, min(1, (at - from) / (to - from)))
    return u * u * u * (u * (u * 6 - 15) + 10)
end

---The logo in the intro: when each part of it comes, and where it is. The mark is drawn round the star,
---its large body over the planet (`IntroCamera` holds them there); it then moves up over the name, and at
---the end the name goes to its place in the menu's sidebar. What it draws is the logo's own shapes
---(`VectorLogo`).
---@class IntroLogo
---@overload fun(self: IntroLogo): IntroLogo class internal
---@overload fun(): IntroLogo class external
local IntroLogo = Class("IntroLogo", function(self)
    self.logo = VectorLogo()
    self.cut = {}
    self.wipe = { 0, 0, 0 }
end)

---Where the logo goes in a window of `w` by `h` pixels.
---@param w number
---@param h number
function IntroLogo:setWindow(w, h)
    if self.w == w and self.h == h then return end
    self.w, self.h = w, h
    self.markScale = MARK_RADIUS * min(h, w / NARROWEST) / MARK_HALF
    local width = min(NAME_WIDTH * w, NAME_WIDTH_BY_HEIGHT * h)
    local top = (h - LOGO_HEIGHT * width) / 2
    self.smallScale = MARK_SHARE * width / (2 * MARK_HALF)
    self.smallY = top + MARK_SHARE * width / 2
    local letters = self.logo.title.letters
    local x0, x1, y0 = letters[1].x0, letters[#letters].x1, letters[2].y0
    self.nameScale = width / (x1 - x0)
    self.nameX = (w - width) / 2 - x0 * self.nameScale
    self.nameY = top + NAME_TOP * width - y0 * self.nameScale
end

---The mark at `t`: the pixel of its middle and its pixels a unit.
---@param t number
---@return number x, number y, number scale
function IntroLogo:markAt(t)
    local at = Config.render.intro.at
    local u = ease(t, at.name, at.name + 1.3)
    local scale = self.markScale * (self.smallScale / self.markScale) ^ u
    return self.w / 2, self.h / 2 + (self.smallY - self.h / 2) * u, scale
end

---Where the splash's line goes: half way between the logo and the picture's lower edge.
---@param letterbox number the picture's shape, its width over its height
---@return number x its middle
---@return number y its letters' foot
function IntroLogo:promptAt(letterbox)
    local width = min(NAME_WIDTH * self.w, NAME_WIDTH_BY_HEIGHT * self.h)
    local logoFoot = (self.h + LOGO_HEIGHT * width) / 2
    local pictureFoot = (self.h + min(self.h, self.w / letterbox)) / 2
    return self.w / 2, logoFoot + 0.6 * (pictureFoot - logoFoot)
end

---The name's place in the menu's sidebar, where its picture shows (the Main view's).
---@return number x, number y, number scale
function IntroLogo:nameInMenu()
    local place, ctx = MenuStyle.SIDEBAR_LOGO, MenuStyle.context()
    local s = place.w / IMAGE_WIDTH * ctx.s
    return (MenuStyle.SIDEBAR_X + place.x) * ctx.s + IMAGE_X * s, (ctx.oy + place.y) * ctx.s + IMAGE_Y * s,
        IMAGE_SCALE * s
end

---Has the logo's pipeline made ahead; in a frame's pass.
function IntroLogo:warm()
    self.logo:warm()
end

---@private
function IntroLogo:drawMark(t, alpha)
    local at, logo, mark, cut = Config.render.intro.at, self.logo, self.logo.mark, self.cut
    local cx, cy, scale = self:markAt(t)
    local x, y = cx - mark.x * scale, cy - mark.y * scale
    if t >= at.orbitDone then
        logo:draw(mark.orbit, x, y, scale, alpha)
    elseif t >= at.arrive then
        local angle = (2 * pi + TIP) * ease(t, at.orbit, at.orbitDone)
        cut.orbit, cut.tip = angle, TIP
        cut.large = ease(t, at.arrive, at.arrive + BODY_SECONDS)
        cut.small = max(0, min(1, (angle - (pi - SMALL_FROM)) / (SMALL_FROM - SMALL_TO)))
        logo:draw(mark.orbit, x, y, scale, alpha, cut)
    end
    for i = 1, #mark.arcs do
        local from = at.arcs + (i - 1) * ARC_EVERY
        local u = max(0, min(1, (t - from) / ARC_SECONDS))
        if u > 0 then
            -- Each closes in on the mark's middle as it comes.
            local s = scale * (1 + (ARC_FROM - 1) * (1 - u) ^ 3)
            logo:draw(mark.arcs[i], cx - mark.x * s, cy - mark.y * s, s, alpha * u)
        end
    end
end

---A letter `u` (0..1) of the way in, settling on its place.
---@private
function IntroLogo:drawLetter(piece, x, y, scale, alpha, u)
    if u <= 0 then return end
    local s = scale * (1 + (LETTER_FROM - 1) * (1 - u) ^ 3)
    local px, py = (piece.x0 + piece.x1) / 2, (piece.y0 + piece.y1) / 2
    self.logo:draw(piece, x + px * (scale - s), y + py * (scale - s), s, alpha * u)
end

---@private
function IntroLogo:drawName(t, alpha, leave)
    local at, logo, title = Config.render.intro.at, self.logo, self.logo.title
    local x, y, scale = self.nameX, self.nameY, self.nameScale
    if leave > 0 then
        local mx, my, ms = self:nameInMenu()
        local s = scale * (ms / scale) ^ leave
        -- Its middle goes straight there while it shrinks.
        local halfW, halfH = title.width / 2, title.height / 2
        local fromX, fromY, toX, toY = x + halfW * scale, y + halfH * scale, mx + halfW * ms, my + halfH * ms
        x, y, scale = fromX + (toX - fromX) * leave - halfW * s, fromY + (toY - fromY) * leave - halfH * s, s
    end
    for i = 1, #ORDER do
        local u = ease(t, at.letters + (i - 1) * LETTER_EVERY, at.letters + (i - 1) * LETTER_EVERY + LETTER_SECONDS)
        self:drawLetter(title.letters[ORDER[i]], x, y, scale, alpha, u)
    end
    for i = 1, #title.redux do
        local from = at.redux + (i - 1) * REDUX_EVERY
        self:drawLetter(title.redux[i], x, y, scale, alpha, ease(t, from, from + REDUX_SECONDS))
    end
    -- The lines run out from REDUX to both sides.
    local u = ease(t, at.redux, at.nameDone)
    if u <= 0 then return end
    local left, right = title.lines[1], title.lines[2]
    local cut, wipe = self.cut, self.wipe
    cut.orbit, cut.wipe = nil, wipe
    wipe[1], wipe[2], wipe[3] = -1, 0, -left.x1 + (left.x1 - left.x0 + left.stroke) * u
    logo:draw(left, x, y, scale, alpha, u < 1 and cut or nil)
    wipe[1], wipe[3] = 1, right.x0 + (right.x1 - right.x0 + right.stroke) * u
    logo:draw(right, x, y, scale, alpha, u < 1 and cut or nil)
    cut.wipe = nil
end

---Draws the logo as it is `t` seconds into the intro, into the current pass.
---@param t number
---@param alpha number the whole logo's
---@param markAlpha number the mark's share of that
---@param leave number how far the name has gone to its place in the menu (0..1)
function IntroLogo:draw(t, alpha, markAlpha, leave)
    local at = Config.render.intro.at
    if t < at.arrive or alpha <= 0 then return end
    self.logo:begin(self.w, self.h)
    if markAlpha > 0 then self:drawMark(t, alpha * markAlpha) end
    if t > at.letters then self:drawName(t, alpha, leave) end
    self.logo:finish()
end

return IntroLogo
