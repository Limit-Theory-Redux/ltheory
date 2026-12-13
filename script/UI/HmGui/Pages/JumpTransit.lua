---@type UIPage
local JumpTransit = UICore.Page {
    name = "Jump_Transit"
}

-- Its backdrop is its own: nothing dims it.
JumpTransit.noDarken = true

local SaveGame = require("Core.Save.SaveGame")
local DrawEx = require("UI.DrawEx")
local GalaxyMap = require("UI.GalaxyMap")
local MapStyle = require("Modules.Map.MapStyle")

-- What the player sees while their ship crosses to another star system (`LimitTheoryRedux:switchSystem`):
-- no loading screen, a minimal overlay in the game's UI language (the docked screens' and the loading
-- screen's type and palette) over the crossing. At the top the destination's name fades in, large,
-- with a line under it (its cluster and region, who holds it), and a few facts of it fade through one
-- after another; at the bottom a row of what is known of it (the system card: who holds it, its people,
-- how dangerous it is, what it is rich in, and its star and worlds once the crossing has charted them)
-- over a thin progress line that says how far the crossing is. Before the exit it all fades out. Behind it the wormhole: a tunnel of light that tears open, rushes past and blooms out
-- at its end (fragment/effect/wormhole.glsl).
-- Design: ai/inter-system-travel.md, section 3.2

---@param hex string "rrggbb"
---@param alpha number|nil
---@return Color
local function rgb(hex, alpha)
    return Color(tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255,
        tonumber(hex:sub(5, 6), 16) / 255, alpha or 1)
end

-- The palette and type of the docked screens and the loading screen.
local UI = {
    Void = rgb("06090d"),
    Line = Color(150 / 255, 180 / 255, 214 / 255, 0.24),
    Ink = rgb("e3eaf2"),
    Ink2 = rgb("a2b1c3"),
    Ink3 = rgb("71819a"),
    Holo = rgb("4aa3ff"),
}
local FONT = { Regular = "Unageo-Regular", Semibold = "Unageo-Semibold", Number = "ShareTechMono" }

-- The title: seconds after the jump it starts to fade in, and seconds it takes.
local TITLE_AFTER, TITLE_FADE = 0.4, 1.1
-- The facts: when the first one comes, how long each stays, and its fades in and out.
local FACTS_AFTER, FACT_SECONDS, FACT_FADE = 1.8, 3.2, 0.6
-- The system card: when its first column comes, and the gap before each next one.
local CARD_AFTER, CARD_STAGGER, CARD_FADE = 1.2, 0.18, 0.7
-- Seconds everything takes to fade out before the exit.
JumpTransit.EXIT_SECONDS = 0.8
-- Seconds the tunnel takes to tear open at the start.
local ENTRY_SECONDS = 1.2
-- The wormhole (fragment/effect/wormhole.glsl), drawn over the whole screen.
local FULLSCREEN = { blend = BlendMode.Disabled, vertex = VertexLayout.Fullscreen }
local wormhole = nil

-- The galaxy's parts as the player reads them (`GalaxySystem.region`); a galaxy of clusters says it
-- by the cluster's name alone.
local REGIONS = { Core = "Galactic Core", Arms = "Spiral Arm", Disc = "Outer Disc", Bar = "Galactic Bar",
    Ring = "Outer Ring", Halo = "Galactic Halo" }

-- The kinds of resource as the player reads them (`GalaxySystem.resources`).
local RESOURCES = { Metals = "Metals", Silicates = "Silicates", Ices = "Ices", Gases = "Gases", Rare = "Rare minerals" }
-- A resource as rich as this (0..1) or richer is worth naming.
local RICH = 0.45

local clock = nil

---The jump under way, or nil.
local function job()
    local j = SaveGame.loading
    return j and j.kind == "jump" and j or nil
end

local function smooth(t)
    return Math.SmoothStep3(Math.Saturate(t))
end

-- The destination's star (rgb, brightness) when nothing better is known: the lane's sky and the flat
-- wormhole draw it in the throat.
JumpTransit.DEFAULT_STAR = { 1.0, 0.86, 0.7, 2.2 }

---How dangerous a system's space is (its `danger`, 0..1), in a word.
---@param danger number
---@return string
local function dangerOf(danger)
    return danger > 0.66 and "Dangerous" or danger > 0.33 and "Moderate" or "Quiet"
end

---People, in millions, as the card says them.
---@param millions number
---@return string
local function population(millions)
    if not millions or millions <= 0 then return "Uninhabited" end
    if millions < 1 then return format("%d thousand", math.max(1, math.floor(millions * 1000 + 0.5))) end
    if millions < 1000 then return format("%.1f million", millions) end
    return format("%.1f billion", millions / 1000)
end

---A star's class, as the card says it: by its type and surface temperature ("G2 yellow dwarf",
---`Config/UI/StarTypes`), or by its temperature alone ("G-type").
---@param kelvin number|nil
---@param starType string|nil
---@return string|nil
function JumpTransit.starClass(kelvin, starType)
    if starType then return require("Config.UI.StarTypes").label(starType, kelvin) end
    if not kelvin or kelvin <= 0 then return nil end
    local class = kelvin >= 30000 and "O" or kelvin >= 10000 and "B" or kelvin >= 7500 and "A"
        or kelvin >= 6000 and "F" or kelvin >= 5300 and "G" or kelvin >= 3900 and "K" or "M"
    return class .. "-type"
end

---What the crossing has charted of the new system once it is built, for the card's last column: its
---star, planets and belts (`LimitTheoryRedux:enterSystem` sets the jump's `charted` from it).
---@param charted { star: string|nil, planets: integer, belts: integer }|nil
---@return string|nil
local function chartedOf(charted)
    if not charted then return nil end
    local parts = {}
    if charted.star then parts[#parts + 1] = charted.star end
    parts[#parts + 1] = format("%d planet%s", charted.planets, charted.planets == 1 and "" or "s")
    if charted.belts > 0 then parts[#parts + 1] = format("%d belt%s", charted.belts, charted.belts == 1 and "" or "s") end
    return table.concat(parts, "  ·  ")
end

-- The map of the crossing: how far round its middle it shows, in lengths of the link crossed; the
-- seconds it takes to move in on the crossing from the whole galaxy; how far it is tilted (the galaxy
-- map's angled view, as the loading screen shows it, north up).
local MAP_REACH = 1.3
local MAP_ZOOM_S = 2.8
local MAP_TILT = math.rad(42)
-- The light flowing along the link crossed: how many pulses, how fast (links a second); the rings going
-- out from the destination: how many at once, and seconds each takes.
local FLOW_PULSES, FLOW_SPEED = 3, 0.45
local RINGS, RING_SECONDS = 2, 2.4

---The crossing from `fromId` to `systemId` for the overlay's map (`drawMap`): the galaxy, the two
---systems, the middle of the link and how far round it the map shows, and who holds each system (the
---history's, for the map's colours).
---@param graph GalaxyGraph
---@param systemId integer
---@param fromId integer
---@return table|nil
local function routeOf(graph, systemId, fromId)
    local a, b = graph.systems[fromId], graph.systems[systemId]
    if not a or not b then return nil end
    local span = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + ((a.z or 0) - (b.z or 0)) ^ 2)
    -- How far the galaxy reaches from its middle, which the map fits before it zooms in.
    local extent = 0
    for _, sys in ipairs(graph.systems) do extent = math.max(extent, math.abs(sys.x), math.abs(sys.y)) end
    local owners = {}
    local last = require("Modules.History").Genesis.last
    if last and last.model then
        for id, hs in pairs(last.model.systems) do owners[id] = hs.owner end
    end
    -- Who holds each system in the colours the history's timelapse and the loading screen give them.
    local factionColor = require("UI.HistoryTimelapse").factionColor
    local color = next(owners) and function(sys)
        local owner = owners[sys.id]
        if owner and owner ~= 0 then return factionColor(owner) end
        return 0.45, 0.50, 0.62
    end or nil
    return { graph = graph, from = fromId, to = systemId, span = span, extent = extent, color = color,
        middle = { (a.x + b.x) / 2, (a.y + b.y) / 2, ((a.z or 0) + (b.z or 0)) / 2 } }
end

---What a jump to the galaxy's system `systemId` from `fromId` says of it, from the galaxy and the game's
---history: its name, the line under it, the facts that fade through, and the card's columns (label,
---value; the last one, the star, is filled in once the crossing has charted the system).
---@param graph GalaxyGraph
---@param systemId integer
---@param fromId integer|nil
---@return { name: string, line: string, facts: string[], card: { label: string, value: string|nil }[] }
function JumpTransit.describe(graph, systemId, fromId)
    local s = graph.systems[systemId]
    local cluster = graph.clusters[s.cluster]
    local parts = {}
    if cluster and cluster.name then parts[#parts + 1] = cluster.name .. " Cluster" end
    if s.region and REGIONS[s.region] then parts[#parts + 1] = REGIONS[s.region] end
    local facts = {}
    local shortName = require("Shared.History.NameCulture").shortName
    local last = require("Modules.History").Genesis.last
    local model = last and last.model
    local hs = model and model.systems[systemId]
    local owner = hs and hs.owner and model.factions[hs.owner]
    if hs then
        if owner then
            parts[#parts + 1] = "held by " .. shortName(owner.name)
            if hs.contested and hs.rival and model.factions[hs.rival] then
                facts[#facts + 1] = "Contested by " .. shortName(model.factions[hs.rival].name)
            end
            if hs.capital then facts[#facts + 1] = "Capital of " .. owner.name end
        else
            parts[#parts + 1] = "unclaimed"
        end
    end
    local from = fromId and graph.systems[fromId]
    if from then
        local dx, dy, dz = s.x - from.x, s.y - from.y, (s.z or 0) - (from.z or 0)
        facts[#facts + 1] = format("%.1f light years from %s", math.sqrt(dx * dx + dy * dy + dz * dz), from.name or "here")
    end
    facts[#facts + 1] = format("%d link%s onward", #s.links, #s.links == 1 and "" or "s")
    local danger = dangerOf(s.danger or 0)
    facts[#facts + 1] = danger == "Moderate" and "Moderate danger" or danger .. " space"
    local habit = s.habitability or 0
    facts[#facts + 1] = habit > 0.66 and "Rich in habitable worlds" or habit > 0.33 and "Some habitable worlds" or "Few habitable worlds"

    local people = hs and population(hs.pop) or "Unknown"
    if hs and (hs.stations or 0) > 0 then
        local n = math.floor(hs.stations + 0.5)
        people = format("%s  ·  %d station%s", people, n, n == 1 and "" or "s")
    end
    local rich = {}
    for kind, v in pairs(s.resources or {}) do
        if v >= RICH then rich[#rich + 1] = { name = RESOURCES[kind] or kind, v = v } end
    end
    table.sort(rich, function(a, b) return a.v > b.v end)
    local wealth = {}
    for i = 1, math.min(2, #rich) do wealth[i] = rich[i].name end
    local card = {
        { label = "HELD BY", value = owner and shortName(owner.name) or (hs and "Unclaimed" or "Unknown") },
        { label = "POPULATION", value = people },
        { label = "SECURITY", value = danger },
        { label = "RESOURCES", value = #wealth > 0 and table.concat(wealth, "  ·  ") or "Poor" },
        { label = "STAR", value = nil, charted = true },
    }
    return { name = s.name or ("System " .. systemId), line = table.concat(parts, "   ·   "), facts = facts, card = card,
        route = fromId and routeOf(graph, systemId, fromId) or nil }
end

function JumpTransit:onInput() end
function JumpTransit:onUpdate(dt) end
function JumpTransit:onPageOpen()
    GameState:SetState(Enums.GameStates.LoadingScreen)
    clock = Engine:getTime()
end
function JumpTransit:onPageClose() end

---Seconds since the overlay opened.
local function elapsed()
    return clock and (Engine:getTime() - clock) or 0
end

---Draws the wormhole over the whole screen.
---@param w number
---@param h number
---@param t number Seconds since the jump
---@param j table The jump
---@param exit number 0..1 How far the exit is
---@param shade number 0..1 How dark the shade behind the text is
local function drawWormhole(w, h, t, j, exit, shade)
    if not wormhole then
        local shader = Cache.Shader("fullscreen_ndc", "effect/wormhole")
        wormhole = { shader = shader, Params = shader:blockType("Params") }
    end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(wormhole.shader, FULLSCREEN))
    local p = pass:alloc(wormhole.Params)
    p.wormTime.x, p.wormTime.y, p.wormTime.z, p.wormTime.w = t, j and j.fraction or 0, smooth(t / ENTRY_SECONDS), exit
    p.wormScreen.x, p.wormScreen.y = w, h
    -- The skies' seeds: the origin's round the throat, the destination's inside it.
    p.wormScreen.z, p.wormScreen.w = j and j.skyFrom or 0, j and j.skyTo or 1
    local star = j and j.star or JumpTransit.DEFAULT_STAR
    p.wormStar.x, p.wormStar.y, p.wormStar.z, p.wormStar.w = star[1], star[2], star[3], star[4]
    -- Behind the title and the lines under it (uv: up from the bottom).
    p.wormShade.x, p.wormShade.y, p.wormShade.z, p.wormShade.w = 0.35 * shade, 0.84, 0.32, 0.13
    pass:drawFullscreen()
end

-- The shadow under the overlay's text: its offset (a share of the size) and how dark it is.
local SHADOW_OFFSET, SHADOW_ALPHA = 0.06, 0.75
-- The shade behind the text at the top: how far down the screen it reaches, and how dark it is at the
-- top; and the one under the progress line at the bottom.
local TOP_SHADE, TOP_SHADE_ALPHA = 0.36, 0.78
local BOTTOM_SHADE, BOTTOM_SHADE_ALPHA = 0.24, 0.66
local SHADE_STRIPS = 48

---Text in a box `x`, `w` wide at `y` (aligned by `ax`, 0 left, 0.5 centre, 1 right; centre when
---nil), with a soft shadow under it, so it reads over the bright sky.
local function text(font, size, str, x, y, w, color, alpha, ax)
    if alpha <= 0.005 or not str or str == "" then return end
    ax = ax or 0.5
    local o = math.max(1, size * SHADOW_OFFSET)
    DrawEx.TextAlpha(font, str, size, x + o, y + o, w, size, 0, 0, 0, alpha * SHADOW_ALPHA, ax, 0.5)
    DrawEx.TextAlpha(font, str, size, x, y, w, size, color.r, color.g, color.b, alpha, ax, 0.5)
end

-- One colour, reused for what the overlay draws (Imm copies it).
local ink = Color(1, 1, 1, 1)

---`ink` as colour `c` at `alpha`.
---@param c Color
---@param alpha number
---@return Color
local function inked(c, alpha)
    ink.r, ink.g, ink.b, ink.a = c.r, c.g, c.b, alpha
    return ink
end

-- The shades' colour.
local SHADE_COLOR = Color(0.01, 0.015, 0.03, 1)

---A shade fading from `alpha` at `from` (screen y) to nothing at `to`, in strips (immediate mode).
local function shade(w, from, to, alpha)
    if alpha <= 0.005 then return end
    local n = SHADE_STRIPS
    for i = 0, n - 1 do
        local t = (i + 0.5) / n
        local a = alpha * (1 - t) * (1 - t)
        -- Whole pixels, each strip ending where the next begins: no row is covered twice.
        local y0 = math.floor(from + (to - from) * i / n + 0.5)
        local y1 = math.floor(from + (to - from) * (i + 1) / n + 0.5)
        local top, height = math.min(y0, y1), math.abs(y1 - y0)
        if height > 0 then DrawEx.SimpleRect(0, top, w, height, inked(SHADE_COLOR, a)) end
    end
end

-- How fast the ship's mark on the map follows the loading (its gap closes by this share a second), and
-- the share of the link it covers by the time the system is built (the exit brings it in).
local ROUTE_FOLLOW, ROUTE_BUILT = 3, 0.9

---How far along its link the ship is drawn on the map (0..1): as far as the next system is built
---(`fraction`, the progress line's), eased so the loading's steps don't jump, and in at the exit.
---@param j table The jump
---@param t number Seconds since the overlay opened
---@param exit number 0..1
---@return number
local function routeProgress(j, t, exit)
    local target = ROUTE_BUILT * Math.Clamp01(j.fraction or 0)
    local dt = Math.Clamp(t - (j.routeAt or t), 0, 0.1)
    j.routeShown = (j.routeShown or 0) + (target - (j.routeShown or 0)) * math.min(1, ROUTE_FOLLOW * dt)
    j.routeAt = t
    return j.routeShown + (1 - j.routeShown) * exit
end

---Draws the map of the crossing (`routeOf`) in a panel at the screen's right, in the galaxy map's look
---(`UI/GalaxyMap`, angled as the galaxy map and the loading screen show it, north up): it opens on the
---whole galaxy and moves in on the crossing; the systems round the link
---crossed in the colours of who holds them, the link bright up to the ship's mark with light flowing
---along it, dim beyond, the two systems named, rings going out from the destination.
---@param route table
---@param w number
---@param h number
---@param scale number
---@param a number 0..1 How much of it is shown
---@param p number 0..1 How far along the link the ship is
---@param t number Seconds since the map began to show
local function drawMap(route, w, h, scale, a, p, t)
    MapStyle.setWindow(w, h)
    local size = math.floor(h * 0.26)
    local x0, y0 = math.floor(w - size - 56 * scale), math.floor((h - size) / 2)
    MapStyle.panel(x0, y0, size, size, a)
    local top = MapStyle.head(x0, y0, size, "Route", format("%.1f ly", route.span), UI.Holo)
    local mx, my, mw, mh = x0 + 1, top, size - 2, y0 + size - top - 1
    route.map = route.map or GalaxyMap(route.graph)
    local move = smooth(t / MAP_ZOOM_S)
    local zoom = route.extent / math.max(route.span * MAP_REACH, 1e-6)
    route.map:draw(mx, my, mw, mh, {
        alpha = a,
        fixedFit = true,
        tiltFlat = true,
        tilt = MAP_TILT,
        points = "small",
        glow = true,
        haze = true,
        highlight = false,
        focusAt = route.middle,
        focusAmount = move,
        -- Zoomed in by a constant factor a second: the move in reads as one steady glide.
        zoom = zoom ^ move,
        tintLinks = route.color == nil,
        color = route.color,
    })
    -- The link crossed over it: bright up to the ship's mark, dim beyond; the destination ringed.
    local fx, fy = route.map:screenOf(route.from)
    local tx, ty = route.map:screenOf(route.to)
    if not fx or not tx then return end
    ClipRect.Push(mx, my, mw, mh)
    -- The route shows once the map has moved in on it.
    local ra = a * smooth((move - 0.6) / 0.4)
    local sx, sy = fx + (tx - fx) * p, fy + (ty - fy) * p
    if ra > 0.005 then
        DrawEx.SimpleLine(fx, fy, tx, ty, inked(UI.Holo, 0.3 * ra), 2)
        DrawEx.SimpleLine(fx, fy, sx, sy, inked(UI.Holo, ra), 2)
        -- Light flowing along the way come, to the ship's mark.
        for k = 0, FLOW_PULSES - 1 do
            local f = (t * FLOW_SPEED / math.max(p, 0.2) + k / FLOW_PULSES) % 1
            local px, py = fx + (sx - fx) * f, fy + (sy - fy) * f
            DrawEx.PointGlow(px, py, 7 * scale, inked(UI.Holo, ra * math.sin(math.pi * f)))
        end
        -- Rings going out from the destination, fading as they grow.
        for k = 0, RINGS - 1 do
            local phase = (t / RING_SECONDS + k / RINGS) % 1
            local r = (6 + 22 * phase) * scale
            local side = 2 * r + 40 * scale
            Imm.Shape(Shape.RingGlow, tx - side / 2, ty - side / 2, side, side, inked(UI.Holo, ra * (1 - phase) ^ 1.5), r, 0, 0, 0)
        end
        DrawEx.Ring(tx, ty, 8 * scale, inked(UI.Holo, ra), false)
        DrawEx.Ring(fx, fy, 5 * scale, inked(UI.Ink2, 0.8 * ra), false)
        -- The ship's mark, breathing.
        local pulse = 1 + 0.25 * math.sin(t * 4)
        DrawEx.PointGlow(sx, sy, 11 * scale * pulse, inked(UI.Holo, ra))
        DrawEx.Circle(sx, sy, 2.5 * scale, inked(UI.Ink, ra))
    end
    -- The two systems' names beside them, on the side away from each other.
    local label, bw = math.floor(12 * scale), math.floor(mw * 0.6)
    for _, n in ipairs({ { route.from, fx, fy, tx, UI.Ink2 }, { route.to, tx, ty, fx, UI.Ink } }) do
        local sys = route.graph.systems[n[1]]
        local x, y, left = n[2], n[3], n[2] < n[4]
        if sys and sys.name then
            text(FONT.Regular, label, sys.name, left and (x - bw - 12 * scale) or (x + 12 * scale), y - label / 2, bw,
                n[5], ra, left and 1 or 0)
        end
    end
    ClipRect.Pop()
end

---How far the exit is (0..1), and how much of the overlay is left (it is gone before the throat's
---light takes over).
local function exitOf(j, now)
    local exit = (j and j.exitAt) and smooth((now - j.exitAt) / JumpTransit.EXIT_SECONDS) or 0
    return exit, 1 - smooth(exit * 2.2)
end

---Draws the overlay of the crossing (immediate mode): the destination's name, the line under it and
---the facts fading through at the centre, the progress line at the bottom. Over the lane's 3D scene, or
---over the wormhole drawn flat (`drawBackdrop`).
---@param w number
---@param h number
function JumpTransit.drawOverlay(w, h)
    local j = job()
    if not j then return end
    local t = elapsed()
    local exit, out = exitOf(j, Engine:getTime())
    local titleA = smooth((t - TITLE_AFTER) / TITLE_FADE) * out
    local barA = smooth((t - 0.2) / 0.6) * out
    local scale = h / 1080
    local info = j.describe
    -- Shades behind the text at the top and the progress line at the bottom.
    shade(w, 0, h * TOP_SHADE, TOP_SHADE_ALPHA * math.max(titleA, barA))
    shade(w, h, h * (1 - BOTTOM_SHADE), BOTTOM_SHADE_ALPHA * barA)

    -- Above the progress line: the system card, its columns fading in one after another.
    local card = info and info.card
    if card and #card > 0 then
        local cw = math.floor(w * 0.145)
        local x0 = math.floor((w - cw * #card) / 2)
        local labelY, valueY = h - 176 * scale, h - 150 * scale
        local labelSize, valueSize = math.floor(11 * scale), math.floor(17 * scale)
        for i, col in ipairs(card) do
            local a = smooth((t - CARD_AFTER - CARD_STAGGER * (i - 1)) / CARD_FADE) * out
            if a > 0.005 then
                local x = x0 + cw * (i - 1)
                local value, color = col.value, UI.Ink
                if col.charted then
                    value = chartedOf(j.charted)
                    if not value then value, color = "Charting…", UI.Ink3 end
                end
                DrawEx.TextAlpha(FONT.Semibold, col.label, labelSize, x, labelY, cw, labelSize,
                    UI.Holo.r, UI.Holo.g, UI.Holo.b, a * 0.85, 0.5, 0.5)
                text(FONT.Regular, valueSize, value, x, valueY, cw, color, a)
                -- A hairline between the columns.
                if i > 1 then
                    DrawEx.SimpleRect(x, labelY - 2 * scale, 1, valueY - labelY + valueSize + 4 * scale,
                        inked(UI.Line, UI.Line.a * a))
                end
            end
        end
    end

    -- Above the throat: the destination's name, the line under it, and the facts fading through. The
    -- middle of the screen is the lane's: the throat ahead, the ship under it.
    local y = h * 0.07
    text(FONT.Semibold, math.floor(15 * scale), "JUMP TO", 0, y, w, UI.Holo, titleA * 0.9)
    text(FONT.Semibold, math.floor(64 * scale), info and info.name or j.name, 0, y + 48 * scale, w, UI.Ink, titleA)
    text(FONT.Regular, math.floor(20 * scale), info and info.line, 0, y + 150 * scale, w, UI.Ink, titleA * 0.92)
    local facts = info and info.facts or {}
    if #facts > 0 and t > FACTS_AFTER then
        local ft = t - FACTS_AFTER
        local i = math.floor(ft / FACT_SECONDS) % #facts + 1
        local into = ft % FACT_SECONDS
        local factA = smooth(into / FACT_FADE) * (1 - smooth((into - (FACT_SECONDS - FACT_FADE)) / FACT_FADE)) * out
        text(FONT.Regular, math.floor(17 * scale), facts[i], 0, y + 204 * scale, w, UI.Ink2, factA)
    end

    -- At the right: the map of the crossing, fading in with the card.
    if info and info.route then
        local mapA = smooth((t - CARD_AFTER) / CARD_FADE) * out
        if mapA > 0.005 then
            drawMap(info.route, w, h, scale, mapA, routeProgress(j, t, exit), t - CARD_AFTER)
        end
    end

    -- The bottom: a thin line across the middle of the screen, how far the crossing is.
    if barA > 0.005 then
        local bw, by = math.floor(w * 0.36), math.floor(h - 64 * scale)
        local bx = math.floor((w - bw) / 2)
        DrawEx.SimpleRect(bx, by, bw, 1, inked(UI.Line, UI.Line.a * barA))
        local fill = math.floor(bw * Math.Clamp01(j.fraction or 0) + 0.5)
        if fill > 0 then DrawEx.SimpleRect(bx, by - 0.5, fill, 2, inked(UI.Holo, barA)) end
        local small = math.floor(12 * scale)
        DrawEx.TextAlpha(FONT.Regular, j.label or "", small, bx, by - 22 * scale, bw, small,
            UI.Ink3.r, UI.Ink3.g, UI.Ink3.b, barA, 0, 0.5)
        DrawEx.TextAlpha(FONT.Number, format("%d%%", math.floor((j.fraction or 0) * 100 + 0.5)), small, bx, by - 22 * scale,
            bw, small, UI.Ink2.r, UI.Ink2.g, UI.Ink2.b, barA, 1, 0.5)
    end
end

---Draws the crossing flat over the whole screen with its overlay (immediate mode): the wormhole
---(fragment/effect/wormhole.glsl) where there is no lane scene to draw it in 3D (`Testbeds/Wormhole`, a
---jump without a ship).
---@param w number
---@param h number
function JumpTransit.drawBackdrop(w, h)
    local j = job()
    local t = elapsed()
    local exit, out = exitOf(j, Engine:getTime())
    drawWormhole(w, h, t, j, exit, smooth((t - TITLE_AFTER) / TITLE_FADE) * out)
    JumpTransit.drawOverlay(w, h)
end

---Draws the throat's light fading into the new system just after the ship came out of the gate.
---@param w number
---@param h number
---@param fade number 1 just out, 0 gone
function JumpTransit.drawArrival(w, h, fade)
    DrawEx.SimpleRect(0, 0, w, h, Color(0.86, 0.92, 1.0, smooth(fade) * 0.9))
end

return JumpTransit
