local DrawEx = require("UI.DrawEx")
local OrbitSpinner = require("UI.OrbitSpinner")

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
--- jumping), the title and a subtitle in the destination's colour, the orbit
--- spinner (UI/OrbitSpinner.lua, the busy cursor's moon and orbit), a
--- progress bar with what is being done, and a tip.
---@class LoadingScreen
local LoadingScreen = {
    current = nil, -- { kind, title, subtitle, color, minTime, shown, finished }
}

local FONT = "Roboto"
local FONT_LIGHT = "RobotoLight"
local FONT_LABEL = "RobotoMedium"
local TEAL = { 0.25, 0.82, 0.75 }
local FADE = 0.7

local TIPS = {
    "Ships too far off to identify show as signatures: louder ships are heard from further away.",
    "A jump drive (a capital's C-class module) reaches systems with no gate between them. It burns Radioactive Isotopes.",
    "Modules come in S, M, L and C classes: a hull takes its own class and smaller.",
    "Press R for the overview; right-click a row for what you can do with it.",
    "The factory's recipes list what your storage can make first.",
    "Stations in other systems keep trading while you are away: their prices move.",
    "Pirates lie in wait among the rocks of asteroid fields, where they are hard to hear.",
    "Bounty boards at stations post named pirates: their signatures show wherever they are.",
    "Hold the right mouse button to look around without turning the ship.",
    "Warp speed drops out on its own before a planet, moon or star; the autopilot flies round them.",
    "Drag one action bar slot onto another to swap them.",
    "Outposts can be guarded by drones or hired mercenaries.",
    "Escape closes what is open first; pressed again, it opens the menu.",
    "A bigger ship holds more targets, and its guns spread over them.",
    "Bounty vouchers are lost with your ship. Cash them in at any lawful station.",
    "A wounded bounty target may flee through a gate. Follow it and you get more time.",
    "Cloaking hides contraband from security scans.",
    "Contracts and bounties earn rank with a realm or clan. Each rank brings a piece of its own gear.",
}

--- A small fixed starfield: { x, y (-1..1 about the centre), b (brightness), s (speed) }.
---@type { a: number, dx: number, dy: number, r: number, b: number, s: number }[]|nil
local stars = nil
local function starfield()
    if stars then return stars end
    stars = {}
    local seed = 12345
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
---@param args { kind: string, title: string, kicker: string|nil, subtitle: string|nil, note: string|nil, from: string|nil, color: number[]|nil, minTime: number|nil, steps: string[]|nil, fadeIn: number|nil }
function LoadingScreen.show(args)
    local tipIndex = math.floor((os.time() + #(args.title or "")) % #TIPS) + 1
    LoadingScreen.current = {
        kind = args.kind or "load",
        title = args.title or "Loading",
        kicker = args.kicker,
        subtitle = args.subtitle,
        from = args.from,
        color = args.color or { 0.6, 0.9, 1.0 },
        minTime = args.minTime or 1.2,
        fadeIn = args.fadeIn or 0,
        steps = args.steps or { "Preparing" },
        tip = args.note or TIPS[tipIndex],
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

    -- The spinner, then the kicker, the title and the subtitle (Edge look:
    -- no band, light type, the accent only on the kicker and the bar)
    local sc = h / 1080
    OrbitSpinner.draw(cx, cy - 150 * sc, 56 * sc, t, alpha)
    if c.kicker then
        DrawEx.TextAlpha(FONT_LABEL, c.kicker:upper(), math.floor(11 * sc + 0.5), 0, cy - 62 * sc, w, 16 * sc,
            TEAL[1], TEAL[2], TEAL[3], alpha, 0.5, 0.5)
    end
    DrawEx.TextAlpha(FONT_LIGHT, c.title:upper(), math.floor(52 * sc + 0.5), 0, cy - 40 * sc, w, 64 * sc,
        0.89, 0.91, 0.93, alpha, 0.5, 0.5)
    if c.subtitle then
        DrawEx.TextAlpha(FONT_LABEL, c.subtitle:upper(), math.floor(11 * sc + 0.5), 0, cy + 30 * sc, w, 16 * sc,
            col[1] * 0.6 + 0.35, col[2] * 0.6 + 0.35, col[3] * 0.6 + 0.35, alpha, 0.5, 0.5)
    end

    -- Progress: toward the stage reached (`stage`/`tick`), creeping smoothly
    -- within long stages, with clamped visual dt so the bar never teleports.
    local barW = math.min(640 * sc, w * 0.6)
    local bx, by = cx - barW / 2, cy + 196 * sc
    local dt = math.max(0, math.min(0.05, t - (c.drawnAt or 0)))
    c.drawnAt = t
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
    DrawEx.SimpleRect(bx, by, barW, 2, Color(1, 1, 1, 0.10 * alpha))
    DrawEx.SimpleRect(bx, by, barW * share, 2, Color(TEAL[1], TEAL[2], TEAL[3], 0.95 * alpha))
    DrawEx.SimpleRect(bx + barW * share - 3, by - 2, 6, 6, Color(0.89, 0.91, 0.93, alpha))
    -- Where from and where to, over the bar (a jump)
    local small = math.floor(13 * sc + 0.5)
    if c.from then
        DrawEx.TextAlpha(FONT, c.from, small, bx, by - 26 * sc, barW, 18 * sc, 0.76, 0.79, 0.82, alpha, 0, 0.5)
        DrawEx.TextAlpha(FONT, c.title, small, bx, by - 26 * sc, barW, 18 * sc, 0.89, 0.91, 0.93, alpha, 1, 0.5)
    end
    local step = c.finished and "Done" or c.stageLabel
        or c.steps[math.min(#c.steps, math.floor(share / 0.92 * #c.steps) + 1)]
    DrawEx.TextAlpha(FONT_LABEL, string.format("%s · %d%%", step, math.floor(share * 100 + 0.5)):upper(),
        math.floor(10 * sc + 0.5), 0, by + 12 * sc, w, 16 * sc, 0.55, 0.58, 0.62, alpha, 0.5, 0.5)

    -- A tip (or the destination's note), at the bottom
    local tipSize = math.max(13, math.floor(15 * sc + 0.5))
    DrawEx.TextAlpha(FONT, c.tip or "", tipSize, w * 0.12, h - 64 * sc - 2 * tipSize, w * 0.76, 2 * tipSize,
        0.55, 0.58, 0.62, alpha, 0.5, 0.5)
end

return LoadingScreen
