local DrawEx = require("UI.DrawEx")
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")
local OrbitSpinner = require("UI.OrbitSpinner")
local PoiIcons = require("UI.PoiIcons")
local ControlsHelp = require("Input.ControlsHelp")

--- The loading screens: starting a new game, loading a save, jumping between
--- systems.
---
--- A screen is shown first (`show`) and held for a moment (`ready` says when
--- the work may start: it never just flashes); the game then builds behind
--- it, and `finish` fades it out over the new scene. It is drawn over
--- everything, menu or game (`draw`), and timed in real time, not the game's.
---
--- The build runs a stage a frame (Meridian:runBuild, a coroutine):
--- each stage says what it is and how far along the whole that is
--- (`stage`), which hands the frame back, so the screen keeps moving and the
--- bar follows the real work. It eases toward the stage reached and creeps
--- on within a long one, never standing still; done, it fills and fades.
---
--- What it shows: a starfield (streaking outward, a jump's warp, when
--- jumping) and a tip. Launching a pilot (a first launch or a relaunch) puts
--- a pilot card at the left -- the pilot's name, a few facts, the steps and
--- a bar -- beside a star system forming step by step, the pilot's ship
--- marker arriving last. The rest (the game starting, a jump) show the title
--- and a subtitle in the destination's colour under the orbit spinner
--- (UI/OrbitSpinner.lua, the busy cursor's moon and orbit), over a progress
--- bar with what is being done.
---@class (exact) LoadingScreenCurrent
---@field kind string "new", "load", "start" or "jump"
---@field title string
---@field kicker string|nil
---@field subtitle string|nil
---@field facts string[]|nil
---@field from string|nil
---@field color number[]
---@field minTime number
---@field fadeIn number
---@field steps string[]
---@field tip string
---@field shown TimeStamp
---@field finished TimeStamp|nil
---@field target number how far the work is (0..1), from `stage` / `tick`
---@field stageAt number when that stage began (seconds since shown)
---@field stageLabel string|nil
---@field share number the bar as drawn, easing toward the target
---@field drawnAt number

---@class (exact) LoadingScreen
---@field current LoadingScreenCurrent|nil
---@field inTask boolean
---@field resetSlice fun()
---@field show fun(args: { kind: string, title: string, kicker?: string, subtitle?: string, note?: string, from?: string, color?: number[], minTime?: number, steps?: string[], fadeIn?: number, facts?: string[] })
---@field yieldFrame fun()
---@field stage fun(label: string, progress: number)
---@field tick fun(progress?: number, label?: string)
---@field ready fun(): boolean
---@field finish fun()
---@field active fun(): boolean
---@field draw fun()
local LoadingScreen = {
    ---@type LoadingScreenCurrent|nil
    current = nil,
}

local FONT = "Roboto"
local FONT_LIGHT = "RobotoLight"
local FONT_LABEL = "RobotoMedium"
local TEAL = { 0.25, 0.82, 0.75 }
local DIM = EdgeStyle.color.dim
local MIN_PX = EdgeStyle.MIN_EFFECTIVE_PX
local FADE = 0.7

---@param designPx number
---@param sc number
---@return integer
local function scaledPx(designPx, sc)
    return math.max(MIN_PX, math.floor(designPx * sc + 0.5))
end

local TIPS = {
    "Ships too far off to identify show as signatures: louder ships are heard from further away.",
    "A jump drive (a capital's C-class module) reaches systems with no gate between them. It burns Radioactive Isotopes.",
    "Modules come in S, M, L and C classes: a hull takes its own class and smaller.",
    "Press {key:General.Overview|R} for the overview; right-click a row for what you can do with it.",
    "The factory's recipes list what your storage can make first.",
    "Stations in other systems keep trading while you are away: their prices move.",
    "Pirates lie in wait among the rocks of asteroid fields, where they are hard to hear.",
    "Bounty boards at stations post named pirates: their signatures show wherever they are.",
    "Hold the right mouse button to look around without turning the ship.",
    "Warp speed drops out on its own before a planet, moon or star; the autopilot flies around them.",
    "Drag one action bar slot onto another to swap them.",
    "Outposts can be guarded by drones or hired mercenaries.",
    "{key:App.Escape|Escape} closes what is open first; pressed again, it opens the menu.",
    "A bigger ship holds more targets, and its guns spread over them.",
    "Bounty vouchers are lost with your ship. Cash them in at any lawful station.",
    "A wounded bounty target may flee through a gate. Follow it and you get more time.",
    "Cloaking hides contraband from security scans.",
    "Contracts and bounties earn rank with a realm or clan. Each rank brings a piece of its own gear.",
}

--- A small fixed starfield: { x, y (-1..1 about the centre), b (brightness), s (speed) }.
---@type { a: number, dx: number, dy: number, r: number, b: number, s: number }[]|nil
local stars = nil
---@return { a: number, dx: number, dy: number, r: number, b: number, s: number }[]
local function starfield()
    if stars then return stars end
    stars = {}
    local seed = 12345
    ---@return number
    local function rnd()
        seed = (seed * 48271) % 2147483647
        return seed / 2147483647
    end
    for i = 1, 260 do
        local a = rnd() * math.pi * 2
        stars[i] = {
            a = a,
            dx = math.cos(a),
            dy = math.sin(a),
            r = rnd(),
            b = 0.25 + 0.75 * rnd() ^ 2,
            s = 0.4 + rnd(),
        }
    end
    return stars
end

---@return number seconds since a timestamp
---@param stamp TimeStamp|nil
local function since(stamp)
    return stamp and stamp:getElapsed() or 0
end

-- Max synchronous build work per frame (seconds) before handing control back
-- to the main loop so the loading screen keeps animating at ~60 FPS.
local SLICE_BUDGET = 0.008
local sliceStart = nil

--- Reset the per-frame cooperative build time slice (called by Meridian:stepBuild).
function LoadingScreen.resetSlice()
    sliceStart = TimeStamp.Now()
end

--- Show a loading screen.
--- `kicker` is the small line over the title ("Jumping to"); `from` the
--- system left behind (a jump); `note` a line at the foot in place of a tip.
--- `fadeIn`: seconds it takes to come up over the view (0: at once).
--- `facts`: short lines under the pilot's name, on a launch ("new", "load").
---@param args { kind: string, title: string, kicker: string|nil, subtitle: string|nil, note: string|nil, from: string|nil, color: number[]|nil, minTime: number|nil, steps: string[]|nil, fadeIn: number|nil, facts: string[]|nil }
function LoadingScreen.show(args)
    local tipIndex = math.floor((os.time() + #(args.title or "")) % #TIPS) + 1
    LoadingScreen.current = {
        kind = args.kind or "load",
        title = args.title or "Loading",
        kicker = args.kicker,
        subtitle = args.subtitle,
        facts = args.facts,
        from = args.from,
        color = args.color or { 0.6, 0.9, 1.0 },
        minTime = args.minTime or 1.2,
        fadeIn = args.fadeIn or 0,
        steps = args.steps or { "Preparing" },
        tip = ControlsHelp.formatText(args.note or TIPS[tipIndex]),
        shown = TimeStamp.Now(),
        finished = nil,
        target = 0.08,      -- how far the work is (0..1), from `stage` / `tick`
        stageAt = 0,        -- when that stage began (seconds since shown)
        stageLabel = nil,
        share = 0,          -- the bar as drawn, easing toward the target
        drawnAt = 0,
    }
    sliceStart = TimeStamp.Now()
end

--- True while a build is running a stage at a time (set by the runner).
LoadingScreen.inTask = false

--- Hand the frame back now, inside a running build (a no-op elsewhere): a
--- cube map being made calls this between its slices (`TexGen.pause`, set
--- by the runner), so the screen keeps moving while planets are made.
---@async
function LoadingScreen.yieldFrame()
    if LoadingScreen.inTask and coroutine.running() then
        sliceStart = TimeStamp.Now()
        coroutine.yield()
    end
end

--- A stage of the work behind the screen: what it is, and how far along the
--- whole it starts (0..1). Inside a running build it hands the frame back,
--- so the screen is drawn before the stage runs; elsewhere it only notes it.
---@param label string
---@param progress number
---@async
function LoadingScreen.stage(label, progress)
    -- A crash mid-build says how far it got
    Core.FFI.Engine.SetCrashFact("building", label)
    local c = LoadingScreen.current
    if c and not c.finished then
        c.stageLabel = label
        c.target = math.max(c.target or 0, math.min(0.97, progress or 0))
        c.stageAt = since(c.shown)
    end
    if LoadingScreen.inTask and coroutine.running() then
        sliceStart = TimeStamp.Now()
        coroutine.yield()
    end
end

--- Cooperative time-sliced checkpoint inside heavy build loops (planets,
--- stations, asteroid pool, NPCs). Updates progress and yields back to the
--- renderer whenever the current frame's build slice exceeds `SLICE_BUDGET`.
--- Safe no-op outside a loading coroutine.
---@param progress number|nil optional updated progress (0..0.97)
---@param label string|nil optional updated stage label
---@async
function LoadingScreen.tick(progress, label)
    local c = LoadingScreen.current
    if c and not c.finished then
        if label then c.stageLabel = label end
        if progress then
            c.target = math.max(c.target or 0, math.min(0.97, progress))
        end
    end
    if LoadingScreen.inTask and coroutine.running() then
        if not sliceStart or since(sliceStart) >= SLICE_BUDGET then
            sliceStart = TimeStamp.Now()
            coroutine.yield()
        end
    end
end

--- Whether the work behind the screen may start: it has been up long enough.
---@return boolean
function LoadingScreen.ready()
    local c = LoadingScreen.current
    return c == nil or since(c.shown) >= math.max(c.minTime, c.fadeIn)
end

--- The work is done: fade out.
function LoadingScreen.finish()
    Core.FFI.Engine.SetCrashFact("building", "")
    local c = LoadingScreen.current
    if c and not c.finished then c.finished = TimeStamp.Now() end
end

--- Whether a screen is up (or fading).
---@return boolean
function LoadingScreen.active()
    return LoadingScreen.current ~= nil
end

------------------------------------------------------------------------------
-- A launch: the pilot card and the forming system
------------------------------------------------------------------------------

local PLANET_COLORS = {
    { 0.79, 0.64, 0.48 }, { 0.50, 0.69, 0.78 }, { 0.66, 0.77, 0.54 }, { 0.60, 0.55, 0.81 }, { 0.82, 0.84, 0.86 },
}
--- How flat the orbits are drawn (seen from above the plane, tilted)
local ORBIT_SQUASH = 0.42

---@param x number
---@return number
local function easeOut(x)
    return 1 - (1 - x) ^ 3
end

---@param x number
---@return number
local function clamp01(x)
    return math.max(0, math.min(1, x))
end

--- A crisp filled disc (DrawEx.Circle is a soft glow).
---@param x number
---@param y number
---@param r number
---@param c Color
local function disc(x, y, r, c)
    local n = 20
    local px, py = x + r, y
    for i = 1, n do
        local a = i / n * math.pi * 2
        local nx, ny = x + math.cos(a) * r, y + math.sin(a) * r
        DrawEx.SimpleTri(x, y, px, py, nx, ny, c)
        px, py = nx, ny
    end
end

--- Part of an orbit, from the top, `share` of the way round.
---@param cx number
---@param cy number
---@param r number
---@param share number
---@param c Color
local function orbitArc(cx, cy, r, share, c)
    local n = math.max(1, math.floor(96 * share + 0.5))
    local a0 = -math.pi / 2
    local px, py = cx + math.cos(a0) * r, cy + math.sin(a0) * r * ORBIT_SQUASH
    for i = 1, n do
        local a = a0 + i / n * share * math.pi * 2
        local nx, ny = cx + math.cos(a) * r, cy + math.sin(a) * r * ORBIT_SQUASH
        DrawEx.SimpleLine(px, py, nx, ny, c, 1)
        px, py = nx, ny
    end
end

--- Corner brackets closing on (x, y), `r` from its centre.
---@param x number
---@param y number
---@param r number
---@param c Color
local function bracket(x, y, r, c)
    local l = r * 0.45
    for _, s in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
        local sx, sy = s[1], s[2]
        DrawEx.SimpleLine(x + sx * r, y + sy * (r - l), x + sx * r, y + sy * r, c, 1.2)
        DrawEx.SimpleLine(x + sx * r, y + sy * r, x + sx * (r - l), y + sy * r, c, 1.2)
    end
end

--- The star system forming: the star lights on the first step, each later
--- step draws an orbit and sets its planet going, and the pilot's ship
--- marker flies in on the last; done, a bracket closes on it.
---@param c LoadingScreenCurrent
---@param p number how far along, 0..1
---@param t number seconds since shown
---@param alpha number
local function drawForming(c, p, t, alpha)
    local w, h = Window:width(), Window:height()
    local cx, cy = w * 0.70, h * 0.52
    local n = #c.steps
    local at = p * n

    -- The star, breathing
    local lit = easeOut(clamp01(at * 1.3))
    if lit > 0 then
        local pulse = 1 + 0.07 * math.sin(t * 1.6) + 0.015 * math.sin(t * 7.3)
        local r = h * 0.085 * lit * pulse
        -- A corona of faint discs that add up toward the middle, so it falls
        -- off smoothly into space, then the photosphere and a white-hot core
        local layers = 28
        for i = layers, 1, -1 do
            local k = i / layers
            DrawEx.Circle(cx, cy, r * (0.3 + 1.2 * k ^ 1.7), Color(1.0, 0.62 + 0.25 * (1 - k), 0.36 + 0.3 * (1 - k),
                0.032 * lit * alpha))
        end
        DrawEx.Circle(cx, cy, r * 0.42, Color(1.0, 0.86, 0.62, 0.55 * lit * alpha))
        DrawEx.Circle(cx, cy, r * 0.26, Color(1.0, 0.97, 0.90, 0.9 * lit * alpha))
    end

    -- An orbit and its planet for each later step
    ---@param i number
    ---@return number
    local function radius(i) return h * (0.08 + i * 0.075) end
    for i = 1, n - 1 do
        local born = clamp01((at - i) * 1.2)
        if born > 0 then
            local r = radius(i)
            orbitArc(cx, cy, r, born, Color(1, 1, 1, 0.14 * born * alpha))
            if born >= 1 then
                local a = t * (0.5 / i) + i * 1.9
                local col = PLANET_COLORS[(i - 1) % #PLANET_COLORS + 1]
                local pr = h * (0.011 + 0.006 * ((i * 7) % 3))
                local px, py = cx + math.cos(a) * r, cy + math.sin(a) * r * ORBIT_SQUASH
                disc(px, py, pr, Color(col[1] * 0.35, col[2] * 0.35, col[3] * 0.35, alpha))
                disc(px - pr * 0.2, py - pr * 0.2, pr * 0.78, Color(col[1], col[2], col[3], alpha))
            end
        end
    end

    -- The pilot's ship flies in on the last step
    local into = clamp01(at - (n - 1))
    if into > 0 then
        local r = radius(math.min(2, n - 1)) * 1.12
        local a = t * 0.22 + 3.9
        local tx, ty = cx + math.cos(a) * r, cy + math.sin(a) * r * ORBIT_SQUASH - h * 0.035
        local k = easeOut(into)
        local sx, sy = tx + (w * 0.98 - tx) * (1 - k), ty + (h * 0.12 - ty) * (1 - k)
        local a2 = math.min(1, into * 3) * alpha
        local size = h * 0.045
        DrawEx.Circle(sx, sy, size * 1.6, Color(TEAL[1], TEAL[2], TEAL[3], 0.45 * a2))
        PoiIcons.draw("ship-small", sx, sy, size * 0.5, { 0.59, 0.94, 0.91 }, a2)
        if c.finished then
            local closing = easeOut(clamp01(since(c.finished) / 0.5))
            bracket(sx, sy, h * (0.05 - 0.018 * closing), Color(TEAL[1], TEAL[2], TEAL[3], 0.85 * closing * alpha))
        end
    end
end

--- The pilot card: the kicker, the pilot's name, the facts, the steps (done,
--- under way, to come) and the bar.
---@param c LoadingScreenCurrent
---@param p number how far along, 0..1
---@param share number the bar
---@param alpha number
local function drawCard(c, p, share, alpha)
    local w, h = Window:width(), Window:height()
    local sc = h / 1080
    local x = math.max(w * 0.08, 64 * sc)
    local cw = math.min(w * 0.40, 760 * sc)
    local n = #c.steps
    local cardH = 330 * sc
    local y = h * 0.5 - cardH / 2

    if c.kicker then
        DrawEx.TextAlpha(FONT_LABEL, c.kicker:upper(), scaledPx(14, sc), x, y, cw, 20 * sc,
            TEAL[1], TEAL[2], TEAL[3], alpha, 0, 0.5)
    end
    DrawEx.TextWrapped(FONT_LIGHT, c.title, scaledPx(56, sc), x, y + 22 * sc, cw, 70 * sc,
        0.89, 0.91, 0.93, alpha, 0, 0.5, 1)
    if c.facts and #c.facts > 0 then
        DrawEx.TextWrapped(FONT, table.concat(c.facts, "   ·   "), scaledPx(16, sc), x, y + 94 * sc, cw,
            36 * sc, DIM.r, DIM.g, DIM.b, alpha, 0, 0, 2)
    end

    local cur = c.finished and n + 1 or math.min(n, math.floor(p * n) + 1)
    local rowH = 32 * sc
    local sy = y + 136 * sc
    for i, step in ipairs(c.steps) do
        local ry = sy + (i - 1) * rowH + rowH / 2
        local dx = x + 5 * sc
        ---@type number, number, number, number
        local tr, tg, tb, ta
        if i < cur then
            disc(dx, ry, 4 * sc, Color(0.50, 0.54, 0.58, alpha))
            tr, tg, tb, ta = 0.50, 0.54, 0.58, alpha
        elseif i == cur then
            DrawEx.Circle(dx, ry, 12 * sc, Color(TEAL[1], TEAL[2], TEAL[3], 0.5 * alpha))
            disc(dx, ry, 4.5 * sc, Color(TEAL[1], TEAL[2], TEAL[3], alpha))
            tr, tg, tb, ta = 0.89, 0.91, 0.93, alpha
        else
            disc(dx, ry, 3.5 * sc, Color(1, 1, 1, 0.18 * alpha))
            tr, tg, tb, ta = 1, 1, 1, 0.24 * alpha
        end
        DrawEx.TextAlpha(FONT, step, scaledPx(17, sc), x + 22 * sc, ry - rowH / 2, cw - 22 * sc, rowH,
            tr, tg, tb, ta, 0, 0.5)
    end

    local by = sy + n * rowH + 22 * sc
    local barW = math.min(360 * sc, cw)
    DrawEx.SimpleRect(x, by, barW, 2, Color(1, 1, 1, 0.10 * alpha))
    DrawEx.SimpleRect(x, by, barW * share, 2, Color(TEAL[1], TEAL[2], TEAL[3], 0.95 * alpha))
    local label = c.finished and "READY" or string.format("%d%%", math.floor(share * 100 + 0.5))
    DrawEx.TextAlpha(FONT_LABEL, label, scaledPx(12, sc), x, by + 10 * sc, barW, 16 * sc,
        DIM.r, DIM.g, DIM.b, alpha, 0, 0.5)

    -- The tip, at the foot under the card
    local tipSize = math.max(13, scaledPx(15, sc))
    DrawEx.TextWrapped(FONT, c.tip or "", tipSize, x, h - 64 * sc - 2 * tipSize, cw, 2 * tipSize,
        DIM.r, DIM.g, DIM.b, alpha, 0, 0.5, 2)
end

--- Draw it, over everything.
function LoadingScreen.draw()
    local c = LoadingScreen.current
    if not c then return end
    local alpha = 1
    if c.fadeIn > 0 then alpha = math.min(1, since(c.shown) / c.fadeIn) ^ 1.5 end
    if c.finished then
        alpha = 1 - since(c.finished) / FADE
        if alpha <= 0 then
            LoadingScreen.current = nil
            return
        end
    end
    local w, h = Window:width(), Window:height()
    local cx, cy = w * 0.5, h * 0.5
    local t = since(c.shown)
    local col = c.color

    -- The dark, and the stars
    DrawEx.SimpleRect(0, 0, w, h, Color(0.01, 0.015, 0.03, alpha))
    local reach = math.sqrt(cx * cx + cy * cy)
    local warp = c.kind == "jump"
    for _, star in ipairs(starfield()) do
        local dx, dy = star.dx, star.dy
        if warp then
            -- Streaking out from the middle, faster and longer as the jump builds
            local speed = star.s * (0.35 + math.min(1.5, t * 0.8))
            local r = (star.r + t * speed * 0.35) % 1
            local r1 = r * r * reach
            local r0 = math.max(0, r1 - (12 + 160 * r * math.min(1, t * 0.6)) * star.s)
            local b = star.b * math.min(1, r * 2.5) * alpha
            DrawEx.SimpleLine(cx + dx * r0, cy + dy * r0, cx + dx * r1, cy + dy * r1,
                Color(0.7 + 0.3 * col[1], 0.7 + 0.3 * col[2], 0.7 + 0.3 * col[3], b), 1.5)
        else
            -- Drifting slowly, twinkling
            local r = (star.r * reach + t * 6 * star.s) % reach
            local x, y = cx + dx * r, cy + dy * r * 0.62
            local tw = 0.6 + 0.4 * math.sin(t * 2.3 * star.s + star.a * 7)
            DrawEx.SimpleRect(x, y, 2, 2, Color(0.85, 0.9, 1.0, star.b * tw * alpha * 0.8))
        end
    end

    -- Progress: toward the stage reached (`stage`/`tick`), creeping smoothly
    -- within long stages, with clamped visual dt so the bar never teleports.
    local dt = math.max(0, math.min(0.05, t - (c.drawnAt or 0)))
    c.drawnAt = t
    ---@type number
    local goal
    if c.finished then
        goal = 1
    else
        local inStage = t - (c.stageAt or 0)
        goal = math.min(0.97, (c.target or 0) + 0.06 * (1 - math.exp(-inStage / 1.8)))
    end
    local rate = c.finished and 12 or 6
    local eased = (c.share or 0) + (goal - (c.share or 0)) * (1 - math.exp(-dt * rate))
    c.share = math.max(c.share or 0, eased)
    local share = c.share

    -- A launch: the pilot card beside the system forming
    if c.kind == "new" or c.kind == "load" then
        local p = c.finished and 1 or math.min(1, share / 0.92)
        drawForming(c, p, t, alpha)
        drawCard(c, p, share, alpha)
        return
    end

    -- The spinner, then the kicker, the title and the subtitle (Edge look:
    -- no band, light type, the accent only on the kicker and the bar)
    local sc = h / 1080
    OrbitSpinner.draw(cx, cy - 150 * sc, 56 * sc, t, alpha)
    if c.kicker then
        DrawEx.TextAlpha(FONT_LABEL, c.kicker:upper(), scaledPx(11, sc), 0, cy - 62 * sc, w, 16 * sc,
            TEAL[1], TEAL[2], TEAL[3], alpha, 0.5, 0.5)
    end
    DrawEx.TextWrapped(FONT_LIGHT, c.title:upper(), scaledPx(52, sc), w * 0.06, cy - 40 * sc, w * 0.88, 64 * sc,
        0.89, 0.91, 0.93, alpha, 0.5, 0.5, 1)
    if c.subtitle then
        DrawEx.TextAlpha(FONT_LABEL, c.subtitle:upper(), scaledPx(11, sc), 0, cy + 30 * sc, w, 16 * sc,
            col[1] * 0.6 + 0.35, col[2] * 0.6 + 0.35, col[3] * 0.6 + 0.35, alpha, 0.5, 0.5)
    end

    local barW = math.min(640 * sc, w * 0.6)
    local bx, by = cx - barW / 2, cy + 196 * sc
    DrawEx.SimpleRect(bx, by, barW, 2, Color(1, 1, 1, 0.10 * alpha))
    DrawEx.SimpleRect(bx, by, barW * share, 2, Color(TEAL[1], TEAL[2], TEAL[3], 0.95 * alpha))
    DrawEx.SimpleRect(bx + barW * share - 3, by - 2, 6, 6, Color(0.89, 0.91, 0.93, alpha))
    -- Where from and where to, over the bar (a jump)
    local small = scaledPx(13, sc)
    if c.from then
        DrawEx.TextAlpha(FONT, c.from, small, bx, by - 26 * sc, barW, 18 * sc, 0.76, 0.79, 0.82, alpha, 0, 0.5)
        DrawEx.TextAlpha(FONT, c.title, small, bx, by - 26 * sc, barW, 18 * sc, 0.89, 0.91, 0.93, alpha, 1, 0.5)
    end
    local step = c.finished and "Done" or c.stageLabel
        or c.steps[math.min(#c.steps, math.floor(share / 0.92 * #c.steps) + 1)]
    DrawEx.TextAlpha(FONT_LABEL, string.format("%s · %d%%", step, math.floor(share * 100 + 0.5)):upper(),
        scaledPx(10, sc), 0, by + 12 * sc, w, 16 * sc, DIM.r, DIM.g, DIM.b, alpha, 0.5, 0.5)

    -- A tip (or the destination's note), at the bottom
    local tipSize = math.max(13, scaledPx(15, sc))
    DrawEx.TextWrapped(FONT, c.tip or "", tipSize, w * 0.12, h - 64 * sc - 2 * tipSize, w * 0.76, 2 * tipSize,
        DIM.r, DIM.g, DIM.b, alpha, 0.5, 0.5, 2)
end

return LoadingScreen
