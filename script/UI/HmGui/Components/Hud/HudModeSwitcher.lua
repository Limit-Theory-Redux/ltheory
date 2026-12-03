-- The quick switcher for the HUD's modes (see HudProfile). Hold the HUD modes
-- key (H, `GeneralActions.HudModes`) and a wheel of the modes on the switcher
-- opens round the reticle: move the mouse toward one and let go, or press its
-- number while the wheel is open, to put it in use. Let go in the middle to
-- keep the mode as it is. A tap of the key goes back to the mode before. The
-- game doesn't pause. When the mode changes, its name pops up at the top of
-- the screen; with fewer than two modes on the switcher, holding the key shows
-- the mode's name and no wheel.
--
-- Given the profile's rules (`rules`, a HudModeRules), picks go through them:
-- a mode picked on the wheel, or by a tap, is a pick by hand. While the rules
-- are on, the wheel's first slot is Auto, which hands the mode back to them;
-- its mark shows while they pick the mode, and the mode they show has a dotted
-- mark.
--
--   local switcher = HudModeSwitcher.new {
--       scale = function() return Window:height() / 1080 * GameState.ui.hudScale end,
--       visible = function() return hudShown end,
--       rules = rules,
--   }
--   view:addContent(switcher)
--   switcher:input()      -- every frame the player could switch; `cancel()` otherwise
--
-- `update(dt, down, dx, dy, number)` is the switcher without the input
-- devices: what the test drives.

local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudPainter = require("UI.HmGui.Components.Hud.Sensor.HudPainter")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local ApplicationBindings = require("States.ApplicationBindings")

local HudModeSwitcher = {}

HudModeSwitcher.HOLD = 0.2                -- seconds held before the wheel opens; shorter is a tap
HudModeSwitcher.OUTER, HudModeSwitcher.INNER = 250, 118 -- the wheel's radii, 1080p pixels
HudModeSwitcher.MIDDLE = 70               -- the pointer this close to the middle picks nothing
HudModeSwitcher.NAME_TIME, HudModeSwitcher.NAME_FADE = 1.5, 0.6 -- the mode's name: shown, then fading
HudModeSwitcher.AUTO = "auto"             -- the Auto slot's id (HudProfile keeps no mode of this id)

local OUTER, INNER, MIDDLE = HudModeSwitcher.OUTER, HudModeSwitcher.INNER, HudModeSwitcher.MIDDLE
local CX, CY = 960, 540   -- the reticle, where the wheel sits
local GAP = 2.4           -- degrees between two slots
local NAME_Y = 150        -- the mode's name, from the top
local FONT = "Unageo-Medium"
local NUMBER_KEYS = { Button.KeyboardKey1, Button.KeyboardKey2, Button.KeyboardKey3, Button.KeyboardKey4,
    Button.KeyboardKey5, Button.KeyboardKey6, Button.KeyboardKey7, Button.KeyboardKey8, Button.KeyboardKey9 }

local COLOR = {
    dim = { 0, 0, 0 }, fill = Color(0.03, 0.06, 0.12, 0.70), fillHover = Color(0.24, 0.55, 0.94, 0.34),
    edge = { 0.29, 0.64, 1.0 }, edgeHover = { 0.37, 0.89, 1.0 }, mark = { 0.90, 0.97, 1.0 },
    icon = Color(0.56, 0.79, 1.0, 1), iconHover = Color(0.90, 0.97, 1.0, 1), glow = Color(0.37, 0.89, 1.0, 0.9),
    name = Color(0.66, 0.83, 0.96, 1), nameHover = Color(1, 1, 1, 1), number = Color(0.66, 0.83, 0.96, 0.6),
    text = Color(1, 1, 1, 1), sub = Color(0.66, 0.83, 0.96, 1),
}
local NO_OUTLINE = Color(0, 0, 0, 0)
local AUTO = HudModeSwitcher.AUTO
local AUTO_SLOT = { name = "Auto", icon = HudModeIcons.AUTO }
local SHOWN_DASH = { 5, 7 } -- the dotted mark of the mode the rules show

--- The slot (1 to n, clockwise from the top) a pointer `dx`, `dy` (1080p
--- pixels from the wheel's middle) is toward, or nil in the middle.
---@param dx number
---@param dy number
---@param n integer
---@return integer|nil
function HudModeSwitcher.slotAt(dx, dy, n)
    if n < 1 or math.sqrt(dx * dx + dy * dy) < MIDDLE then return nil end
    local a = math.deg(math.atan2(dy, dx)) + 90 -- 0 up, clockwise
    return math.floor(((a + 360 + 180 / n) % 360) / (360 / n)) % n + 1
end

--- A new switcher.
---@param args { scale: fun(): number, visible: (fun(): boolean)|nil, profile: table|nil, rules: table|nil }
--- `profile`: the HUD profile it switches (HudProfile by default; a test's own);
--- `rules`: its rules (a HudModeRules for the same profile), or nil for none.
function HudModeSwitcher.new(args)
    local profile = args.profile or require("UI.HmGui.Components.Hud.HudProfile")
    local rules = args.rules
    local visible = args.visible or function() return true end
    local painter = HudPainter.new()
    local clock, lastTime

    local switcher = {
        open = false,   -- the wheel is open
        slots = {},     -- the modes on the wheel while it's open
        hover = nil,    -- the slot the pointer is toward
        held = nil,     -- seconds the key has been held; nil while it's up
        used = false,   -- this hold already did something (a number, or the name shown)
        px = 0, py = 0, -- the pointer, 1080p pixels from the wheel's middle
        named = nil,    -- the mode whose name shows, and for how long it has
        namedAge = math.huge,
    }

    --- The modes on the wheel: Auto first while the rules are on, then the
    --- modes on the switcher.
    local function wheelSlots()
        local ids = profile.switcherModes()
        if not (rules and rules:on()) then return ids end
        local slots = { AUTO }
        for i, id in ipairs(ids) do slots[i + 1] = id end
        return slots
    end

    --- Slot `id`'s name and icon: a mode's, or Auto's.
    local function slotOf(id)
        if id == AUTO then return AUTO_SLOT end
        return profile.mode(id)
    end

    --- The name of the mode the rules pick, or nil.
    local function rulesPickName()
        local mode = rules and rules:rulesPick() and profile.mode(rules:rulesPick())
        return mode and mode.name
    end

    --- Shows mode `id`'s name at the top of the screen (for `AUTO`, Auto and
    --- the rules' mode).
    function switcher:showName(id)
        self.named, self.namedAge = id, 0
    end

    --- How much the mode's name shows, 0 to 1.
    function switcher:nameAlpha()
        local age = self.namedAge - HudModeSwitcher.NAME_TIME
        if age <= 0 then return 1 end
        return math.max(0, 1 - age / HudModeSwitcher.NAME_FADE)
    end

    --- Puts mode `id` in use and closes the wheel; `AUTO` hands the mode back
    --- to the rules. With rules, a mode is picked by hand, and its name shows
    --- even if it was in use (it holds now).
    function switcher:pick(id)
        self.open, self.hover = false, nil
        if id == AUTO then
            if rules then rules:resume() end
            self:showName(AUTO)
        elseif rules then
            rules:pick(id)
            self:showName(id)
        elseif profile.setMode(id) then
            self:showName(id)
        end
    end

    --- Closes the wheel and forgets the key (the HUD went away while it was held).
    function switcher:cancel()
        self.open, self.hover, self.held = false, nil, nil
    end

    -- The key is down: count how long it has been, and once held HOLD seconds,
    -- open the wheel (or, with fewer than two modes on it, show the mode's name).
    local function hold(dt)
        if switcher.held then
            switcher.held = switcher.held + dt
        else
            switcher.held, switcher.used = 0, false
        end
        if switcher.open or switcher.used or switcher.held < HudModeSwitcher.HOLD then return end
        switcher.slots = wheelSlots()
        if #switcher.slots >= 2 then
            switcher.open, switcher.px, switcher.py, switcher.hover = true, 0, 0, nil
        else
            switcher:showName(profile.modeInUse())
            switcher.used = true
        end
    end

    -- The wheel is open: move the pointer (kept on the wheel) and pick the slot
    -- of a number key pressed.
    local function steer(dx, dy, number)
        local px, py = switcher.px + dx, switcher.py + dy
        local r = math.sqrt(px * px + py * py)
        if r > OUTER then px, py = px * OUTER / r, py * OUTER / r end
        switcher.px, switcher.py = px, py
        switcher.hover = HudModeSwitcher.slotAt(px, py, #switcher.slots)
        if number and switcher.slots[number] then
            switcher:pick(switcher.slots[number])
            switcher.used = true
        end
    end

    -- The key is let go: pick the slot the pointer is toward (none in the
    -- middle), or after a tap, go back to the mode before.
    local function letGo()
        if switcher.open then
            if switcher.hover then switcher:pick(switcher.slots[switcher.hover]) else switcher.open = false end
        elseif not switcher.used and switcher.held < HudModeSwitcher.HOLD then
            local changed
            if rules then changed = rules:back() else changed = profile.back() end
            if changed then switcher:showName(profile.modeInUse()) end
        end
        switcher.held = nil
    end

    --- One frame: `dt` real seconds, `down` whether the key is held, `dx`, `dy`
    --- how far the mouse moved (1080p pixels), `number` a number key pressed
    --- this frame (1 to 9) or nil.
    ---@param dt number
    ---@param down boolean
    ---@param dx number
    ---@param dy number
    ---@param number integer|nil
    function switcher:update(dt, down, dx, dy, number)
        self.namedAge = self.namedAge + dt
        if down then
            hold(dt)
            if self.open then steer(dx, dy, number) end
        elseif self.held then
            letGo()
        end
    end

    --- Reads the key, the mouse and the number keys for this frame. The key
    --- with Ctrl held is time acceleration's (ApplicationBindings.timeAccelDown),
    --- not the switcher's.
    function switcher:input()
        clock = clock or TimeStamp.Now()
        local now = clock:getElapsed()
        local dt = lastTime and math.min(0.1, now - lastTime) or 0
        lastTime = now
        local binding = GeneralActions.HudModes
        binding:update(dt)
        local s = args.scale()
        local delta = Input:mouse():delta()
        local number
        if self.open then
            for i, key in ipairs(NUMBER_KEYS) do
                if Input:isPressed(key) then number = i end
            end
        end
        self:update(dt, binding:isDown() and not ApplicationBindings.ctrlDown(), delta.x / s, delta.y / s, number)
    end

    -- Drawing, at 1080p places through the painter.
    local s = 1
    local X, Y = painter.X, painter.Y

    --- A piece of the ring band between radii `r0` and `r1`.
    local function band(color, r0, r1, start, sweep)
        Gui:wedge(color, (r1 - r0) * s, start, sweep, false)
        Gui:setFixedSize(2 * r1 * s, 2 * r1 * s)
        Gui:setPosition(X(CX) - r1 * s, Y(CY) - r1 * s)
    end

    --- Text centred on x, y with a dark halo.
    local function text(str, x, y, size, color)
        local w, h = 700 * s, size * 1.6 * s
        Gui:beginStackContainer()
        Gui:setClipping(false)
        Gui:setFixedSize(w, h)
        Gui:setPosition(X(x) - w / 2, Y(y) - h / 2)
        Gui:textOutlined(str, Cache.Font(FONT, math.max(9, math.floor(size * s + 0.5))), color, NO_OUTLINE,
            Color(0, 0.02, 0.04, 0.6 * color.a))
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
    end

    local function polar(a, r) return CX + math.sin(math.rad(a)) * r, CY - math.cos(math.rad(a)) * r end

    --- The edges of the slot from `a0` degrees, `sweep` wide: bright while the
    --- pointer is toward it.
    local function slotEdges(a0, sweep, hover)
        local edge, width, look, alpha = COLOR.edge, 1.5, "line", 0.38
        if hover then edge, width, look, alpha = COLOR.edgeHover, 2.5, "neon", 1 end
        painter.arc(edge, alpha, width, CX, CY, OUTER, a0, sweep, look)
        painter.arc(edge, alpha, width, CX, CY, INNER, a0, sweep, look)
        for _, a in ipairs({ a0, a0 + sweep }) do
            local x0, y0 = polar(a, INNER)
            local x1, y1 = polar(a, OUTER)
            painter.line(edge, alpha, width, x0, y0, x1, y1, look)
        end
    end

    --- The mark outside the slot from `a0` degrees, `sweep` wide, of slot `id`:
    --- bright on the mode in use, or on Auto while the rules pick the mode
    --- (`auto`), then dotted on the mode they show.
    local function slotMark(id, inUse, auto, a0, sweep)
        if (id == AUTO and auto) or (id == inUse and not auto) then
            painter.arc(COLOR.mark, 1, 4, CX, CY, OUTER + 10, a0 + 3, sweep - 6, "neon")
        elseif id == inUse then
            painter.arc(COLOR.mark, 0.8, 2.5, CX, CY, OUTER + 10, a0 + 3, sweep - 6, "line", SHOWN_DASH)
        end
    end

    --- Slot `i` of the wheel, mode `id` (or Auto), `step` degrees wide: its
    --- band, its edges, its mark, its icon, name and number.
    local function drawSlot(i, id, step, inUse, auto)
        local mode = slotOf(id)
        local hover = i == switcher.hover
        local c = (i - 1) * step
        local a0, sweep = c - step / 2 + GAP / 2, step - GAP
        band(hover and COLOR.fillHover or COLOR.fill, INNER, OUTER, a0, sweep)
        slotEdges(a0, sweep, hover)
        slotMark(id, inUse, auto, a0, sweep)
        local ix, iy = polar(c, 172)
        HudModeIcons.draw(mode.icon, X(ix), Y(iy - 8), 46 * s, hover and COLOR.iconHover or COLOR.icon,
            hover and COLOR.glow or nil)
        text(string.upper(mode.name), ix, iy + 31, 15, hover and COLOR.nameHover or COLOR.name)
        if i <= #NUMBER_KEYS then
            local nx, ny = polar(c, OUTER - 15)
            text(tostring(i), nx, ny, 13, COLOR.number)
        end
    end

    --- The wheel's middle: the name of the mode the pointer is toward (or of
    --- the mode in use) and what to do.
    local function drawMiddle(n, inUse)
        painter.round("circle", { 0.03, 0.06, 0.12 }, 0.82, CX, CY, INNER - 16)
        painter.round("ring", COLOR.edge, 0.3, CX, CY, INNER - 16)
        local hoveredId = switcher.hover and switcher.slots[switcher.hover]
        local hovered = hoveredId and slotOf(hoveredId)
        local shown = hovered or profile.mode(inUse)
        local name = Color(COLOR.text.r, COLOR.text.g, COLOR.text.b, hovered and 1 or 0.55)
        text(string.upper(shown and shown.name or ""), CX, CY - 4, 30, name)
        local hint = "Move toward a mode"
        if hoveredId == AUTO then
            hint = rulesPickName() and "The rules pick " .. rulesPickName() or "The rules pick the mode"
        elseif hovered then
            hint = "Let go to switch"
        end
        text(hint, CX, CY + 26, 15, COLOR.sub)
        text(string.format("or press 1-%d", math.min(n, #NUMBER_KEYS)), CX, CY + 45, 15,
            Color(COLOR.sub.r, COLOR.sub.g, COLOR.sub.b, 0.7))
    end

    local function drawWheel()
        local n, step = #switcher.slots, 360 / #switcher.slots
        local inUse = profile.modeInUse()
        local auto = rules ~= nil and rules:inControl() -- Auto's mark, and a dotted one on the mode in use
        painter.round("circle", COLOR.dim, 0.35, CX, CY, OUTER + 50)
        for i, id in ipairs(switcher.slots) do drawSlot(i, id, step, inUse, auto) end
        drawMiddle(n, inUse)
    end

    local function drawName(alpha)
        local mode = slotOf(switcher.named)
        if not mode then return end
        local label = string.upper(mode.name)
        if switcher.named == AUTO and rulesPickName() then label = label .. ": " .. string.upper(rulesPickName()) end
        local size = 34
        local w = Cache.Font(FONT, math.max(9, math.floor(size * s + 0.5))):getSize2(label).x / s
        local icon, gap = 40, 14
        local left = CX - (icon + gap + w) / 2
        HudModeIcons.draw(mode.icon, X(left + icon / 2), Y(NAME_Y), icon * s, Color(0.90, 0.97, 1.0, alpha),
            Color(COLOR.glow.r, COLOR.glow.g, COLOR.glow.b, 0.9 * alpha))
        text(label, left + icon + gap + w / 2, NAME_Y, size, Color(0.90, 0.97, 1.0, alpha))
    end

    switcher.state = UICore.ComponentState {
        visible = function() return visible() and (switcher.open or switcher:nameAlpha() > 0) end,
    }

    function switcher:render()
        s = args.scale()
        local W, H = Window:width(), Window:height()
        painter.begin(s)
        painter.anchor(W / 2 - CX * s, H / 2 - CY * s)
        Gui:beginStackContainer()
        Gui:setClipping(false)
        local alpha = self:nameAlpha()
        if alpha > 0 and self.named then drawName(alpha) end
        if self.open and #self.slots > 0 then drawWheel() end
        Gui:endContainer()
        Gui:setPosition(0, 0)
        Gui:setPercentSize(100, 100)
    end

    return switcher
end

return HudModeSwitcher
