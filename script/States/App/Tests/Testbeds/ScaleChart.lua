-- Scale chart: one of each ship kind, drone kind, station kind and asteroid base type, each built as the game
-- spawns it and at that size, drawn as a flat outline at true relative scale (LTHEORY_SCALE_SEEDS=<n>: the
-- stations grown from grammars, each kind from n seeds). Each design gets a side view (length across, height
-- up) over a top view (length across, beam up; a station grown from a grammar, flat round its axis, its plan
-- view: beam across, height up), filled from its meshes' triangles, its station parts included, and labelled
-- with its kind and its largest size in metres. There are three bands, each at its own scale with a scale bar
-- and known lengths beside it: the stations (at the midpoint of their `radiusM`), the asteroid bases and the
-- largest ship; the big ships and capital hulls; and the small ships and drones, zoomed in. A resize lays the
-- chart out again. Every design's sizes go to the log as well, and each design's build time (its hull generated
-- and its occlusion baked: the first of a design, so nothing is cached).
--
-- LTHEORY_SCALE_SHOT=<png> saves the chart and quits; LTHEORY_SCALE_STYLE=<style> builds every design in
-- that hull style (the independents' by default).

local Application           = require("States.Application")
local Registry              = require("Core.ECS.Registry")
local DrawEx                = require("UI.DrawEx")
local ConstructManager      = require("Modules.Constructs.Managers.ConstructManager")
local HullGenerators        = require("Modules.Constructs.Managers.Generators.HullGenerators")
local AsteroidBaseGenerator = require("Modules.Constructs.Managers.Generators.AsteroidBaseGenerator")
local StationMotionSystem   = require("Modules.Constructs.Systems.StationMotionSystem")
local CameraEntity          = require("Modules.Cameras.Entities").Camera
local CameraManager         = require("Modules.Cameras.Managers.CameraManager")
local CameraDataComponent   = require("Modules.Cameras.Components.CameraDataComponent")
local OrbitCameraController = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local HullStyles            = require("Shared.Definitions.HullStyleDefs")
local ShipKinds             = require("Shared.Definitions.ShipKindDefs")
local DroneKinds            = require("Shared.Definitions.DroneKindDefs")
local StationEconomies      = require("Shared.Definitions.StationEconomyDefs")
local HullOutline           = require("Shared.Helpers.HullOutline")
local SpawnerSystem         = require("Modules.Spawning.Systems.SpawnerSystem")
local Rulesets              = require("Config.Gen.Rulesets")
local ScaleConfig           = require("Config.Gen.UniverseScaleConfig")

---@class ScaleChartTestbed: Application
local ScaleChartTestbed = Subclass("ScaleChartTestbed", Application)

local SEED = 20261220
local SHOT = os.getenv("LTHEORY_SCALE_SHOT")
local STYLE = os.getenv("LTHEORY_SCALE_STYLE")
-- The frame the designs' meshes are read on (their station parts placed by then), and the frame the chart
-- is saved on.
local READ_FRAME, SHOT_FRAME = 5, 30
-- Raster cells per screen pixel, for a sharp chart on a high-density screen.
local CELLS = 2
local FONT, FONT_SIZE, LABEL_SIZE = "Unageo-Medium", 15, 11
local PAPER = Color(0.05, 0.13, 0.25, 1)
local GRID = Color(0.30, 0.50, 0.75, 0.10)
local FILL = Color(0.55, 0.78, 1.00, 0.55)
local EDGE = Color(0.92, 0.97, 1.00, 1)
local REFERENCE = Color(1.00, 0.78, 0.35, 1)
local REFERENCE_INK = { 1.00, 0.78, 0.35, 1 }
local INK = { 0.88, 0.94, 1.00, 1 }
local DIM = { 0.60, 0.74, 0.90, 1 }

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end
local function midpoint(range) return (range[1] + range[2]) / 2 end

---A table's keys, sorted, so the chart's designs and their seeds are the same every run.
local function namesOf(t)
    local names = {}
    for name in pairs(t) do names[#names + 1] = name end
    table.sort(names)
    return names
end

---A length in metres as the chart writes it: "1,234 m", or "3.2 km" from 10 km.
local function lengthText(m)
    if m >= 10000 then return string.format("%.1f km", m / 1000) end
    local s = string.format("%d", math.floor(m + 0.5))
    while true do
        local t, n = s:gsub("^(%d+)(%d%d%d)", "%1,%2")
        s = t
        if n == 0 then break end
    end
    return s .. " m"
end

function ScaleChartTestbed:onInit()
    self.world = Physics.Create()
    self.world:setLengthUnit(Config.game.physics.lengthUnit)
    self.constructs = ConstructManager(Registry, self.world)
    -- A camera, which the station parts are placed for; nothing is drawn through it.
    local camera = CameraEntity()
    CameraManager:registerCamera("ScaleChart", camera)
    local controller = OrbitCameraController(camera, { distance = 1, minDistance = 0.001, maxDistance = 5 })
    camera:get(CameraDataComponent):setController(controller)
    CameraManager:setActiveCamera("ScaleChart")
    local style = STYLE and HullStyles.styles[STYLE] or HullStyles.forFactionType(nil)
    self.styleName = style.name or STYLE or "Industrial"
    self.designs = {}
    local slot = 0
    -- Each design far from the others (stations are a few km across).
    local function nextPosition()
        slot = slot + 1
        return Position(slot * metres(20000), 0, 0)
    end
    local function add(design, build)
        local start = TimeStamp.Now()
        local ok, handle = pcall(build)
        if ok and handle then
            design.handle = handle
            design.buildS = start:getElapsed()
            self.designs[#self.designs + 1] = design
        else
            Log.Warn("ScaleChart: no %s: %s", design.label, tostring(handle))
        end
    end

    -- A ship's hull at the size the game gives this design of it (`SpawnerSystem.scaleOf`), or at `scale`.
    -- Hulls of the large size and up go in the big ships' band.
    local hullScale = Config.game.shipHulls.scale
    local function ship(label, loadout, kind, generation, scale)
        local seed = SEED + #self.designs * 7919
        local config = { hull = kind.hull or Enums.ShipHulls.Solo, position = nextPosition(), isKinematic = true,
            generation = generation, sizeClass = kind.sizeClass, loadout = loadout,
            flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"] }
        config.scale = scale or SpawnerSystem.scaleOf(config, seed)
        local band = hullScale[config.hull] >= hullScale[Enums.ShipHulls.Large] and "big" or "small"
        add({ label = label, band = band, spawnRadiusM = config.scale / metres(1) }, function()
            return self.constructs:createShip({
                seed = seed,
                shipType = generation and generation.id == HullGenerators.Legacy.Basic and Enums.ShipType.Basic
                    or Enums.ShipType.Fighter,
                config = config,
            })
        end)
    end
    -- The ships as `SpawnerSystem:buildHull` builds them.
    for _, name in ipairs(namesOf(ShipKinds)) do
        local kind = ShipKinds[name]
        ship(name, name, kind, HullStyles.generationOf(style, kind.style or name))
    end
    -- The drones as `DroneSystem:launch` builds them: the industrial style's where the style has none.
    for _, name in ipairs(namesOf(DroneKinds)) do
        local kind = DroneKinds[name]
        if kind.scale then
            ship(name .. " drone", nil, kind, HullStyles.generationOf(style, "Drone")
                or HullStyles.generationOf(HullStyles.styles.Industrial, "Drone"), kind.scale)
        end
    end

    -- The stations as `SpawnerSystem:spawnStation` builds them: the body rescaled to the radius asked for,
    -- here the midpoint of the kind's `radiusM`.
    local kinds = namesOf(StationEconomies)
    table.sort(kinds, function(a, b)
        local ma, mb = midpoint(StationEconomies[a].radiusM), midpoint(StationEconomies[b].radiusM)
        if ma ~= mb then return ma < mb end
        return a < b
    end)
    -- With LTHEORY_SCALE_SEEDS=<n>, the kinds grown from grammars only, each from n seeds: their variety.
    local seeds = tonumber(os.getenv("LTHEORY_SCALE_SEEDS")) or 1
    if seeds > 1 then
        local grown = {}
        for _, kind in ipairs(kinds) do
            if Rulesets.Stations.Standard.grammar[kind] then grown[#grown + 1] = kind end
        end
        local each = {}
        for _, kind in ipairs(grown) do
            for v = 1, seeds do each[#each + 1] = { kind = kind, variant = v } end
        end
        kinds = each
    end
    for i, entry in ipairs(kinds) do
        local kind = type(entry) == "table" and entry.kind or entry
        local variant = type(entry) == "table" and entry.variant or 1
        local radius = metres(midpoint(StationEconomies[kind].radiusM))
        -- A station grown from a grammar lies flat round its axis (z): its plan view in place of its top view.
        local forced = os.getenv("LTHEORY_STATION_GRAMMAR")
        local stations = Rulesets.Stations.Standard
        local plan = forced ~= "0" and (stations.grammars[forced or ""] ~= nil or stations.grammar[kind] ~= nil)
        local label = seeds > 1 and (kind .. " " .. variant) or kind
        local spec = { label = label, band = "stations", station = true, spawnRadiusM = radius / metres(1),
            plan = plan }
        add(spec, function()
            local handle = self.constructs:createStation({
                seed = SEED + i * 104729 + (variant - 1) * 7919,
                config = { position = nextPosition(), scale = radius, isKinematic = true,
                    generation = HullStyles.stationGenerationOf(style, kind) },
            })
            local body = handle.rigidBody
            body:setScale(body:getScale() * radius / body:getBoundingRadius())
            return handle
        end)
    end
    -- An asteroid base of each type, of the type's own station kind, as large as its rock
    -- (`SpawnerSystem:buildBase`); none with LTHEORY_SCALE_NO_BASE=1.
    local bases = os.getenv("LTHEORY_SCALE_NO_BASE") == "1" and {} or Rulesets.Bases.Standard.types
    for i, name in ipairs(namesOf(bases)) do
        add({ label = "Base: " .. name, band = "stations", station = true }, function()
            local base = AsteroidBaseGenerator:generate(SEED + i * 31, name, self.styleName)
            return self.constructs:createAsteroidBase({ base = base, position = nextPosition() })
        end)
    end
    self.frames = 0
end

---Reads every design's meshes and measures it.
function ScaleChartTestbed:readDesigns()
    Log.Info("ScaleChart: %s style; sizes in metres (length along z, beam x, height y)", self.styleName)
    Log.Info("ScaleChart: %-24s %9s %9s %9s %9s %12s %9s", "design", "length", "beam", "height", "largest",
        "spawn radius", "triangles")
    for _, d in ipairs(self.designs) do
        local g = HullOutline.geometryOf(d.handle)
        d.geometry = g
        d.length, d.beam, d.height = g.hi[3] - g.lo[3], g.hi[1] - g.lo[1], g.hi[2] - g.lo[2]
        d.largest = math.max(d.length, d.beam, d.height)
        d.sideArea = HullOutline.area(g, "side")
        Log.Info("ScaleChart: %-24s %9.0f %9.0f %9.0f %9.0f %12s %9d", d.label, d.length, d.beam, d.height, d.largest,
            d.spawnRadiusM and string.format("%.0f", d.spawnRadiusM) or "-", g.triangles)
    end
    -- How solid each design is: its side view's area, the share of its length x height box that fills, and
    -- the side of a square of that area.
    Log.Info("ScaleChart: %-24s %12s %8s %10s %9s", "design", "side area", "filled", "solid side", "build")
    for _, d in ipairs(self.designs) do
        Log.Info("ScaleChart: %-24s %10.0f m2 %7.0f%% %8.0f m %7.0f ms", d.label, d.sideArea,
            100 * d.sideArea / math.max(d.length * d.height, 1e-6), math.sqrt(d.sideArea), d.buildS * 1000)
    end
    self.measured = true
end

---Lays the chart out for a screen this size.
function ScaleChartTestbed:layOut()
    local byLabel = {}
    for _, d in ipairs(self.designs) do byLabel[d.label] = d end
    local function band(name)
        local list = {}
        for _, d in ipairs(self.designs) do if d.band == name then list[#list + 1] = d end end
        table.sort(list, function(a, b) return a.length < b.length end)
        return list
    end
    local stations, big, small = band("stations"), band("big"), band("small")
    -- The station band carries the largest ship and a fighter for scale, the big ships' band a frigate.
    local largestShip = big[#big]
    if largestShip then table.insert(stations, 1, largestShip) end
    if byLabel.Fighter then table.insert(stations, 1, byLabel.Fighter) end
    if byLabel.Frigate then table.insert(big, 1, byLabel.Frigate) end

    local W, H = self.resX, self.resY
    local top = 44
    local heights = { 0.47, 0.28, 0.25 }
    local y = top
    self.bands = {}
    local specs = {
        { title = "Stations at the midpoint of their size, asteroid bases, the largest ship and a fighter",
            items = stations, refs = { { "ISS", 109 }, { "1 km", 1000 }, { "Star Destroyer", 1600 } } },
        { title = "Big ships and capital hulls, with a frigate", items = big,
            refs = { { "ISS", 109 }, { "1 km", 1000 } } },
        { title = "Small ships and drones, zoomed in", items = small, refs = { { "Boeing 747", 71 }, { "ISS", 109 } } },
    }
    for i, spec in ipairs(specs) do
        for _, ref in ipairs(spec.refs) do
            spec.items[#spec.items + 1] = { ref = true, label = ref[1], length = ref[2], largest = ref[2],
                height = 0, beam = 0 }
        end
        local h = (H - top - 8) * heights[i]
        self.bands[i] = self:layoutBand(spec, 24, y, W - 48, h)
        y = y + h
    end
end

---The bands follow the window: every design keeps its geometry, so only the layout runs again.
function ScaleChartTestbed:onResize(sx, sy)
    if self.measured then self:layOut() end
end

-- Space a card takes beyond its views: the gap after it, between its views and for its two label lines; the
-- least width a card takes, for its labels; a known length's bar; the band's title and its right margin
-- (the scale bar).
local CARD_GAP, VIEW_GAP, LABEL_H, LABEL_W, BAR_H, TITLE_H, REF_W = 14, 6, 28, 64, 10, 22, 150

---The width a card takes at `scale`, and its height.
local function cardSize(d, scale)
    local across = d.plan and math.max(d.length, d.beam) or d.length
    local w = math.max(across * scale, LABEL_W) + CARD_GAP
    if d.ref then return w, BAR_H + LABEL_H end
    return w, (d.height + (d.plan and d.height or d.beam)) * scale + VIEW_GAP + LABEL_H
end

---Lays a band's cards out in rows across `w` at the largest scale that fits them in `h`, and rasterizes
---their views at it.
function ScaleChartTestbed:layoutBand(spec, x, y, w, h)
    local cardsW = w - REF_W
    local function fit(scale)
        local rows, rowW, rowH, total = {}, 0, 0, 0
        local current = {}
        for _, d in ipairs(spec.items) do
            local cw, ch = cardSize(d, scale)
            if rowW + cw > cardsW and #current > 0 then
                rows[#rows + 1] = { items = current, h = rowH }
                total = total + rowH
                current, rowW, rowH = {}, 0, 0
            end
            current[#current + 1] = d
            rowW, rowH = rowW + cw, math.max(rowH, ch)
        end
        if #current > 0 then
            rows[#rows + 1] = { items = current, h = rowH }
            total = total + rowH
        end
        local widest = 0
        for _, d in ipairs(spec.items) do widest = math.max(widest, (cardSize(d, scale))) end
        return total <= h - TITLE_H and widest <= cardsW, rows
    end
    local lo, hi = 1e-6, 100
    for _ = 1, 50 do
        local mid = math.sqrt(lo * hi)
        if fit(mid) then lo = mid else hi = mid end
    end
    local scale = lo
    local _, rows = fit(scale)
    local band = { title = spec.title, x = x, y = y, w = w, h = h, scale = scale, cards = {} }
    local cy = y + TITLE_H
    for _, row in ipairs(rows) do
        local cx = x
        for _, d in ipairs(row.items) do
            local card = { design = d, x = cx, y = cy, rowH = row.h }
            if not d.ref then
                card.side = HullOutline.rasterize(d.geometry, "side", scale * CELLS)
                card.top = HullOutline.rasterize(d.geometry, d.plan and "plan" or "top", scale * CELLS)
            end
            band.cards[#band.cards + 1] = card
            cx = cx + (cardSize(d, scale))
        end
        cy = cy + row.h
    end
    return band
end

local function drawSpans(spans, x, y, color)
    local inv = 1 / CELLS
    for i = 1, #spans, 3 do
        DrawEx.SimpleRect(x + spans[i + 1] * inv, y + spans[i] * inv, spans[i + 2] * inv, inv, color)
    end
end

local function text(s, size, x, y, w, color, alignX)
    DrawEx.TextAlpha(FONT, s, size, x, y, w, size + 4, color[1], color[2], color[3], color[4], alignX or 0, 0.5)
end

---A round length no longer than `m`: 1, 2 or 5 times a power of ten.
local function roundLength(m)
    local p = 10 ^ math.floor(math.log10(m))
    for _, f in ipairs({ 5, 2, 1 }) do
        if f * p <= m then return f * p end
    end
    return p
end

function ScaleChartTestbed:drawBand(band)
    text(band.title, FONT_SIZE, band.x, band.y + 2, band.w, INK)
    for _, card in ipairs(band.cards) do
        local d = card.design
        if d.ref then
            -- A known length: a bar with ticks at its ends.
            local px = math.max(d.length * band.scale, 1)
            DrawEx.SimpleRect(card.x, card.y + 4, px, 3, REFERENCE)
            DrawEx.SimpleRect(card.x, card.y, 1, BAR_H, REFERENCE)
            DrawEx.SimpleRect(card.x + px - 1, card.y, 1, BAR_H, REFERENCE)
            text(d.label, LABEL_SIZE, card.x, card.y + BAR_H + 2, LABEL_W * 2, REFERENCE_INK)
            text(lengthText(d.length), LABEL_SIZE, card.x, card.y + BAR_H + 15, LABEL_W * 2, DIM)
            goto continue
        end
        drawSpans(card.side.fill, card.x, card.y, FILL)
        drawSpans(card.side.edge, card.x, card.y, EDGE)
        local topY = card.y + card.side.h / CELLS + VIEW_GAP
        drawSpans(card.top.fill, card.x, topY, FILL)
        drawSpans(card.top.edge, card.x, topY, EDGE)
        local labelY = topY + card.top.h / CELLS + 2
        local labelW = math.max(card.side.w / CELLS, 60)
        text(d.label, LABEL_SIZE, card.x, labelY, labelW, INK)
        text(lengthText(d.largest), LABEL_SIZE, card.x, labelY + 13, labelW, DIM)
        ::continue::
    end
    -- The scale bar and the known lengths, at the band's right.
    local rx, ry = band.x + band.w - REF_W + 16, band.y + TITLE_H + 6
    local barM = roundLength((REF_W - 30) / band.scale)
    local barPx = barM * band.scale
    DrawEx.SimpleRect(rx, ry, barPx, 3, EDGE)
    for i = 0, 4 do DrawEx.SimpleRect(rx + barPx * i / 4, ry - 3, 1, 9, EDGE) end
    text(lengthText(barM), LABEL_SIZE, rx, ry + 12, REF_W, INK)
    DrawEx.SimpleRect(band.x, band.y + band.h - 2, band.w, 1, GRID)
end

function ScaleChartTestbed:onRender(data)
    self.frames = self.frames + 1
    StationMotionSystem:update()
    if self.frames == READ_FRAME then
        self:readDesigns()
        self:layOut()
    end
    self:immediateUI(function()
        DrawEx.SimpleRect(0, 0, self.resX, self.resY, PAPER)
        for gx = 0, self.resX, 40 do DrawEx.SimpleRect(gx, 0, 1, self.resY, GRID) end
        for gy = 0, self.resY, 40 do DrawEx.SimpleRect(0, gy, self.resX, 1, GRID) end
        text(string.format("Scale chart: ships and stations as the game spawns them (%s style). Side view over "
            .. "top view, each band at its own scale.", self.styleName), FONT_SIZE + 2, 24, 14, self.resX - 48, INK)
        for _, band in ipairs(self.bands or {}) do self:drawBand(band) end
    end)
end

function ScaleChartTestbed:onPostRender(data)
    Application.onPostRender(self, data)
    if not SHOT then return end
    if self.frames == SHOT_FRAME then
        self:captureSave(SHOT)
        Log.Info("ScaleChart: saved %s", SHOT)
    elseif self.frames > SHOT_FRAME + 5 then
        self:quit()
    end
end

return ScaleChartTestbed
