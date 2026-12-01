-- Galaxy testbed: generates a galaxy from a galaxy ruleset (`Shared/Galaxy`) and draws it: systems
-- coloured by cluster (or by a field), links by kind, a topological view and the cluster graph, and
-- the galaxy's numbers (links per system, dead ends, clusters, generation time).
--
--   LTHEORY_MUTE=1 ./bin/ltr Testbeds/Galaxy
--
-- Keys: N new seed, S size, C connection, K clustering, W wild links, D 2D/3D, V view (map,
-- topological, clusters, side), F colour (cluster, density, habitability, danger, resources,
-- ruleset, region), P system size (normal, small, tiny: links show better), left/right turn a 3D
-- galaxy, up/down tilt it, R turns it on its own, H stretches its height in the side view.
--
-- Environment (all optional):
--   LTHEORY_GALAXY_SEED        the seed (default 1)
--   LTHEORY_GALAXY_RULESET     a galaxy ruleset of `Config.Gen.Rulesets.Galaxies` (default StandardGalaxy)
--   LTHEORY_GALAXY_SIZE        Single, Small, Normal or Huge (`GalaxySettings.sizes`)
--   LTHEORY_GALAXY_COUNT       an exact number of systems instead
--   LTHEORY_GALAXY_CONNECTION  Sparse, Normal or Dense
--   LTHEORY_GALAXY_CLUSTERING  Low, Normal or High
--   LTHEORY_GALAXY_WILD        0 for no wild links
--   LTHEORY_GALAXY_DIMS        2 or 3
--   LTHEORY_GALAXY_SHAPE       force a shape (Enums.Gen.GalaxyShapes)
--   LTHEORY_GALAXY_VIEW        map, topo, clusters or side (edge-on, to see a 3D galaxy's height)
--   LTHEORY_GALAXY_COLOR       cluster, density, habitability, danger, resource:<kind>, ruleset, region
--   LTHEORY_GALAXY_YAW         a 3D galaxy's turn, degrees (default 30)
--   LTHEORY_GALAXY_TILT        a 3D galaxy's tilt from straight above, degrees (default 60)
--   LTHEORY_GALAXY_POINTS      normal, small or tiny: how large systems are drawn
--   LTHEORY_GALAXY_STRETCH     the side view's height stretch (default 1: true scale)
--   LTHEORY_GALAXY_SPREAD      the ruleset's maxSpread (placement: widest spacing over the narrowest)
--   LTHEORY_GALAXY_BENCH       sizes to time (e.g. "100,1000"), logged, then quits
-- Design: doc/script/galaxy.md

local Application = require('States.Application')
local DrawEx = require('UI.DrawEx')
local Galaxy = require('Shared.Galaxy')
local GalaxySettings = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
local Rulesets = require('Config.Gen.Rulesets')

---@class GalaxyTestbed: Application
local GalaxyTest = Subclass("GalaxyTestbed", Application)

local VIEWS = { "map", "topo", "clusters", "side" }
local VIEW_NAMES = { map = "Map", topo = "Topological", clusters = "Cluster graph", side = "Side" }
-- System sizes: how large systems are drawn, and how strong their glow.
local POINT_SIZES = { "normal", "small", "tiny" }
local POINT_SCALE = { normal = 1, small = 0.55, tiny = 0.3 }
local GLOW_SCALE = { normal = 4, small = 2.5, tiny = 0 }
local STRETCHES = { 1, 3, 6 }
local SIZES = { "Single", "Small", "Normal", "Huge" }
local CONNECTIONS = { "Sparse", "Normal", "Dense" }
local CLUSTERINGS = { "Low", "Normal", "High" }

-- Distinct cluster colours; neighbouring clusters get different ones.
local PALETTE = {
    { 0.95, 0.45, 0.35 }, { 0.35, 0.75, 0.95 }, { 0.55, 0.90, 0.40 }, { 0.95, 0.80, 0.30 },
    { 0.75, 0.50, 0.95 }, { 0.30, 0.90, 0.80 }, { 0.95, 0.55, 0.80 }, { 0.70, 0.70, 0.95 },
    { 0.95, 0.65, 0.20 }, { 0.50, 0.95, 0.65 }, { 0.40, 0.55, 0.95 }, { 0.85, 0.95, 0.45 },
}

local RULESET_COLORS = {
    StandardSolarSystem = { 0.95, 0.85, 0.55 },
    StandardBinarySolarSystem = { 0.45, 0.75, 1.0 },
    StandardTrinarySolarSystem = { 0.85, 0.45, 1.0 },
    SinglePlanetWithBelt = { 0.65, 0.95, 0.55 },
}

local REGION_COLORS = {
    Core = { 1.0, 0.85, 0.5 }, Bar = { 1.0, 0.6, 0.3 }, Arms = { 0.5, 0.8, 1.0 }, Disc = { 0.6, 0.6, 0.85 },
    Ring = { 0.4, 1.0, 0.8 }, Clusters = { 0.95, 0.5, 0.8 }, Halo = { 0.5, 0.5, 0.55 },
}

local function indexOf(list, value)
    for i, v in ipairs(list) do if v == value then return i end end
    return 1
end

local function cycle(list, value)
    return list[indexOf(list, value) % #list + 1]
end

---A ramp from deep blue through teal to yellow-white, for fields.
local function ramp(v)
    v = math.max(0, math.min(1, v))
    if v < 0.5 then
        local t = v / 0.5
        return 0.15 + 0.05 * t, 0.2 + 0.6 * t, 0.55 + 0.25 * t
    end
    local t = (v - 0.5) / 0.5
    return 0.2 + 0.8 * t, 0.8 + 0.15 * t, 0.8 - 0.4 * t
end

function GalaxyTest:onInit()
    self.font = Cache.Font('Unageo-Medium', 14)
    self.titleFont = Cache.Font('Exo2Bold', 20)
    self.seed = tonumber(os.getenv('LTHEORY_GALAXY_SEED')) or 1
    self.rulesetName = os.getenv('LTHEORY_GALAXY_RULESET') or "StandardGalaxy"
    self.settings = {
        size = os.getenv('LTHEORY_GALAXY_SIZE') or "Normal",
        count = tonumber(os.getenv('LTHEORY_GALAXY_COUNT')),
        connection = os.getenv('LTHEORY_GALAXY_CONNECTION') or "Normal",
        clustering = os.getenv('LTHEORY_GALAXY_CLUSTERING') or "Normal",
        wildLinks = os.getenv('LTHEORY_GALAXY_WILD') ~= "0",
        dimensions = tonumber(os.getenv('LTHEORY_GALAXY_DIMS')),
    }
    self.shape = os.getenv('LTHEORY_GALAXY_SHAPE')
    self.view = os.getenv('LTHEORY_GALAXY_VIEW') or "map"
    self.color = os.getenv('LTHEORY_GALAXY_COLOR') or "cluster"
    self.yaw = math.rad(tonumber(os.getenv('LTHEORY_GALAXY_YAW')) or 30)
    self.tilt = math.rad(tonumber(os.getenv('LTHEORY_GALAXY_TILT')) or 60)
    self.spin = false
    self.points = os.getenv('LTHEORY_GALAXY_POINTS') or "normal"
    self.stretch = tonumber(os.getenv('LTHEORY_GALAXY_STRETCH')) or 1

    local bench = os.getenv('LTHEORY_GALAXY_BENCH')
    if bench then
        self:bench(bench)
        self.done = true
        return
    end
    self:generate()
end

---The galaxy ruleset with the settings (and a forced shape) applied.
---@return Ruleset
function GalaxyTest:ruleset()
    local base = Rulesets.Galaxies[self.rulesetName] or Rulesets.Galaxies.StandardGalaxy
    local ruleset = GalaxySettings.apply(base, self.settings)
    if self.shape then ruleset.galaxy.shape = { type = Enums.Gen.Rule.Fixed, value = self.shape } end
    ruleset.galaxy.maxSpread = tonumber(os.getenv('LTHEORY_GALAXY_SPREAD')) or ruleset.galaxy.maxSpread
    return ruleset
end

function GalaxyTest:generate()
    local clock = TimeStamp.Now()
    self.graph = Galaxy.Generator.generate(self:ruleset(), self.seed)
    self.generateS = clock:getElapsed()
    -- Round trip through the saved form, as a game would load it.
    clock = TimeStamp.Now()
    local text = self.graph:serialize()
    local loaded = Galaxy.Graph.deserialize(text)
    self.saveS = clock:getElapsed()
    self.saveBytes = #text
    self.saveOk = loaded ~= nil and loaded:serialize() == text
    -- The save's hash: the same seed and settings give the same one in every run.
    self.saveHash = string.format("%08x", Hash.FNVStr32(text))
    self.summary = self.graph:summary()
    self.layout = nil
    self.clusterLayout = nil
    self:colorClusters()
    self:buildColors()
    local s, st = self.summary, self.graph.stats
    Log.Info("Galaxy: seed %d %s %s %dD: %d systems, %d links (%d tree, %d extra, %d wild), %d dead ends, %d clusters (%d-%d), %d cluster links, connected %s",
        self.seed, self.graph.ruleset, self.graph.shape, self.graph.dims, s.systems, s.links, s.kinds.tree, s.kinds.extra,
        s.kinds.wild, s.deadEnds, s.clusters, s.minCluster, s.maxCluster, s.clusterLinks, tostring(s.connected))
    Log.Info("Galaxy:   %.1f ms (placement %.1f, links %.1f, clusters %.1f, fields %.1f, systems %.1f); save %d bytes (hash %s), %.1f ms, round trip %s",
        self.generateS * 1000, st.placementS * 1000, st.linksS * 1000, st.clustersS * 1000, st.fieldsS * 1000,
        st.systemsS * 1000, self.saveBytes, self.saveHash, self.saveS * 1000, self.saveOk and "ok" or "DIFFERS")
end

---Times generation at each size, flat and with height, three seeds each, and logs it.
---@param sizes string
function GalaxyTest:bench(sizes)
    for size in sizes:gmatch("%d+") do
        for _, dims in ipairs({ 2, 3 }) do
            self.settings.count, self.settings.dimensions = tonumber(size), dims
            local ruleset = self:ruleset()
            local worst, sum = 0, 0
            local parts = { placementS = 0, linksS = 0, clustersS = 0, fieldsS = 0, systemsS = 0 }
            for seed = 1, 3 do
                local clock = TimeStamp.Now()
                local graph = Galaxy.Generator.generate(ruleset, seed)
                local s = clock:getElapsed()
                worst, sum = math.max(worst, s), sum + s
                for k in pairs(parts) do parts[k] = parts[k] + graph.stats[k] / 3 end
            end
            Log.Info("Galaxy bench: %s systems %dD: mean %.1f ms, worst %.1f ms (placement %.1f, links %.1f, clusters %.1f, fields %.1f, systems %.1f)",
                size, dims, sum / 3 * 1000, worst * 1000, parts.placementS * 1000, parts.linksS * 1000,
                parts.clustersS * 1000, parts.fieldsS * 1000, parts.systemsS * 1000)
        end
    end
end

---Gives each cluster a palette colour no neighbouring cluster has (where the palette allows).
function GalaxyTest:colorClusters()
    local graph = self.graph
    self.clusterColor = {}
    for _, c in ipairs(graph.clusters) do
        local used = {}
        for _, o in ipairs(c.links) do
            local k = self.clusterColor[o]
            if k then used[k] = true end
        end
        local pick = (c.id - 1) % #PALETTE + 1
        for k = 0, #PALETTE - 1 do
            local candidate = (c.id - 1 + k * 5) % #PALETTE + 1
            if not used[candidate] then
                pick = candidate
                break
            end
        end
        self.clusterColor[c.id] = pick
    end
end

---The colour each system is drawn in, for the current colouring.
function GalaxyTest:buildColors()
    local graph = self.graph
    self.systemColor = {}
    self.systemGlow = {}
    local mode = self.color
    for i, s in ipairs(graph.systems) do
        local r, g, b
        if mode == "density" then
            r, g, b = ramp(s.density)
        elseif mode == "habitability" then
            r, g, b = ramp(s.habitability)
        elseif mode == "danger" then
            r, g, b = ramp(s.danger)
        elseif mode:find("^resource:") then
            r, g, b = ramp(s.resources[mode:sub(10)] or 0)
        elseif mode == "ruleset" then
            local c = RULESET_COLORS[s.ruleset] or { 0.7, 0.7, 0.7 }
            r, g, b = c[1], c[2], c[3]
        elseif mode == "region" then
            local c = REGION_COLORS[s.region] or { 0.7, 0.7, 0.7 }
            r, g, b = c[1], c[2], c[3]
        else
            local c = PALETTE[self.clusterColor[s.cluster] or 1]
            r, g, b = c[1], c[2], c[3]
        end
        self.systemColor[i] = Color(r, g, b, 1)
        self.systemGlow[i] = Color(r, g, b, 0.35)
    end
    self.linkColors = {
        tree = Color(0.75, 0.8, 0.9, 0.55),
        extra = Color(0.55, 0.6, 0.75, 0.4),
        wild = Color(1.0, 0.35, 0.85, 0.75),
        cross = Color(0.95, 0.95, 1.0, 0.6),
    }
end

---The colourings to cycle through: the fixed ones and one per resource kind.
function GalaxyTest:colorModes()
    local modes = { "cluster", "density", "habitability", "danger" }
    local kinds = {}
    local first = self.graph.systems[1]
    for kind in pairs(first and first.resources or {}) do kinds[#kinds + 1] = kind end
    table.sort(kinds)
    for _, kind in ipairs(kinds) do modes[#modes + 1] = "resource:" .. kind end
    modes[#modes + 1] = "ruleset"
    modes[#modes + 1] = "region"
    return modes
end

function GalaxyTest:onInput(data)
    self:handleAppInput()
    if self.done then return end
    local regenerate = false
    if Input:isPressed(Button.KeyboardN) then
        self.seed = self.seed + 1
        regenerate = true
    end
    if Input:isPressed(Button.KeyboardS) then
        self.settings.count = nil
        self.settings.size = cycle(SIZES, self.settings.size)
        regenerate = true
    end
    if Input:isPressed(Button.KeyboardC) then
        self.settings.connection = cycle(CONNECTIONS, self.settings.connection)
        regenerate = true
    end
    if Input:isPressed(Button.KeyboardK) then
        self.settings.clustering = cycle(CLUSTERINGS, self.settings.clustering)
        regenerate = true
    end
    if Input:isPressed(Button.KeyboardW) then
        self.settings.wildLinks = not self.settings.wildLinks
        regenerate = true
    end
    if Input:isPressed(Button.KeyboardD) then
        self.settings.dimensions = self.graph.dims == 3 and 2 or 3
        regenerate = true
    end
    if Input:isPressed(Button.KeyboardV) then self.view = cycle(VIEWS, self.view) end
    if Input:isPressed(Button.KeyboardP) then self.points = cycle(POINT_SIZES, self.points) end
    if Input:isPressed(Button.KeyboardH) then self.stretch = cycle(STRETCHES, self.stretch) end
    if Input:isPressed(Button.KeyboardF) then
        self.color = cycle(self:colorModes(), self.color)
        self:buildColors()
    end
    local dt = data:deltaTime()
    if Input:isDown(Button.KeyboardLeft) then self.yaw = self.yaw - dt * 0.8 end
    if Input:isDown(Button.KeyboardRight) then self.yaw = self.yaw + dt * 0.8 end
    if Input:isDown(Button.KeyboardUp) then self.tilt = math.max(0, self.tilt - dt * 0.8) end
    if Input:isDown(Button.KeyboardDown) then self.tilt = math.min(math.pi / 2, self.tilt + dt * 0.8) end
    if Input:isPressed(Button.KeyboardR) then self.spin = not self.spin end
    if self.spin then self.yaw = self.yaw + dt * 0.25 end
    if regenerate then self:generate() end
end

function GalaxyTest:onPreRender(data)
    Application.onPreRender(self, data)
    if self.done then
        self:quit()
        return
    end
    -- The topological layout settles over a few frames (at once when captured).
    if self.view == "topo" then
        if not self.layout then self.layout = Galaxy.Layout(self.graph, 300) end
        self.layout:run(self.captureMode and 300 or 15)
    end
    if self.view == "clusters" and not self.clusterLayout then
        self.clusterLayout = self:buildClusterLayout()
    end
end

---The cluster graph as a graph of its own, laid out topologically.
function GalaxyTest:buildClusterLayout()
    local graph = self.graph
    local cg = Galaxy.Graph({ dims = 2 })
    for i, c in ipairs(graph.clusters) do
        cg.systems[i] = { id = i, x = c.x, y = c.y, z = 0, links = {} }
    end
    local lengths = {}
    for _, cl in ipairs(graph.clusterLinks) do
        cg:addLink(cl.a, cl.b, "tree")
        lengths[#lengths + 1] = cl.length
    end
    table.sort(lengths)
    cg.medianLink = lengths[math.max(1, math.floor(#lengths / 2))] or 1
    local layout = Galaxy.Layout(cg, 200)
    layout:run(200)
    return layout
end

---Screen placement of points: a function from galaxy coordinates to screen x, y and nearness (-0.5
---far .. 0.5 near, for depth cues), fitted into the box. A 3D galaxy's map is turned by the yaw and
---tilted from straight above; the side view looks at the plane edge-on (heights stretched by
---`stretch`).
function GalaxyTest:projector(xs, ys, zs, x0, y0, w, h)
    local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
    local tilt = 0
    local stretch = 1
    if self.view == "side" then
        tilt, stretch = math.pi / 2, self.stretch
    elseif self.graph.dims == 3 and self.view == "map" then
        tilt = self.tilt
    end
    local cy, sy = math.cos(self.yaw), math.sin(self.yaw)
    local ct, st = math.cos(tilt), math.sin(tilt)
    -- Turned about the axis by the yaw, then tilted: screen right, screen up, towards the viewer.
    local function rot(x, y, z)
        z = (z or 0) * stretch
        if tilt == 0 then return x, y, 0 end
        local u, v = x * cy - y * sy, x * sy + y * cy
        return u, v * ct + z * st, z * ct - v * st
    end
    for i = 1, #xs do
        local u, v = rot(xs[i], ys[i], zs and zs[i])
        minX, minY, maxX, maxY = math.min(minX, u), math.min(minY, v), math.max(maxX, u), math.max(maxY, v)
    end
    local spanX, spanY = math.max(maxX - minX, 1e-6), math.max(maxY - minY, 1e-6)
    local scale = math.min(w / spanX, h / spanY) * 0.92
    local cx, cyy = 0.5 * (minX + maxX), 0.5 * (minY + maxY)
    local depthScale = 1 / math.max(spanX, spanY)
    return function(x, y, z)
        local u, v, d = rot(x, y, z)
        return x0 + w * 0.5 + (u - cx) * scale, y0 + h * 0.5 - (v - cyy) * scale, d * depthScale
    end, scale
end

function GalaxyTest:drawSystems(project, xs, ys, zs)
    local graph = self.graph
    -- Links first, under the systems.
    for _, link in ipairs(graph.links) do
        local ax, ay = project(xs[link.a], ys[link.a], zs and zs[link.a])
        local bx, by = project(xs[link.b], ys[link.b], zs and zs[link.b])
        local color = self.linkColors[link.kind] or self.linkColors.extra
        if link.kind ~= "wild" and self.color == "cluster" and graph.systems[link.a].cluster ~= graph.systems[link.b].cluster then
            color = self.linkColors.cross
        end
        Imm.Line(ax, ay, bx, by, color, link.kind == "wild" and 1.5 or 1.2)
    end
    local n = #graph.systems
    local big = n <= 30 and 6 or (n <= 150 and 4 or 2.6)
    for i, s in ipairs(graph.systems) do
        local x, y, near = project(xs[i], ys[i], zs and zs[i])
        -- In a 3D view, nearer systems are drawn larger.
        local r = big * POINT_SCALE[self.points] * (0.7 + 0.6 * s.density) * (1 + 0.9 * near)
        if GLOW_SCALE[self.points] > 0 then DrawEx.PointGlow(x, y, r * GLOW_SCALE[self.points], self.systemGlow[i]) end
        DrawEx.Circle(x, y, math.max(r, 1), self.systemColor[i])
        if i == graph.start then
            Imm.Shape(Shape.Ring, x - r * 3, y - r * 3, r * 6, r * 6, self.systemColor[i], r * 2.4)
        end
    end
end

function GalaxyTest:drawClusters(x0, y0, w, h)
    local graph, layout = self.graph, self.clusterLayout
    local project = self:projector(layout.x, layout.y, nil, x0, y0, w, h)
    local maxCount = 1
    for _, cl in ipairs(graph.clusterLinks) do maxCount = math.max(maxCount, #cl.links) end
    for _, cl in ipairs(graph.clusterLinks) do
        local ax, ay = project(layout.x[cl.a], layout.y[cl.a])
        local bx, by = project(layout.x[cl.b], layout.y[cl.b])
        local wild = false
        for _, li in ipairs(cl.links) do if graph.links[li].kind == "wild" then wild = true end end
        Imm.Line(ax, ay, bx, by, wild and self.linkColors.wild or self.linkColors.tree, 1 + 3 * #cl.links / maxCount)
    end
    for _, c in ipairs(graph.clusters) do
        local x, y = project(layout.x[c.id], layout.y[c.id])
        local col = PALETTE[self.clusterColor[c.id] or 1]
        local r = 4 + 1.6 * math.sqrt(#c.systems)
        DrawEx.PointGlow(x, y, r * 3, Color(col[1], col[2], col[3], 0.35))
        DrawEx.Circle(x, y, r, Color(col[1], col[2], col[3], 1))
        self.font:draw(tostring(#c.systems), x + r + 2, y - r, Color(0.9, 0.92, 1, 0.85))
    end
end

function GalaxyTest:drawStats(x, y)
    local graph, s, st = self.graph, self.summary, self.graph.stats
    local white, dim = Color(0.92, 0.94, 1, 1), Color(0.6, 0.65, 0.75, 1)
    local lines = {
        { string.format("%s  seed %d", graph.ruleset, self.seed), white },
        { graph.dims == 3 and string.format("%s, 3D, radius %.0f ly, thickness %.0f ly", graph.shape, graph.radius,
            graph.radius * graph.thickness) or string.format("%s, 2D, radius %.0f ly", graph.shape, graph.radius), dim },
        { string.format("Size %s  Connection %s  Clustering %s  Wild %s",
            self.settings.count and tostring(self.settings.count) or self.settings.size,
            self.settings.connection, self.settings.clustering, self.settings.wildLinks and "on" or "off"), dim },
        { "", dim },
        { string.format("%d systems, %d links (%.2f per system)", s.systems, s.links, s.meanDegree), white },
        { string.format("  %d tree, %d extra, %d wild", s.kinds.tree, s.kinds.extra, s.kinds.wild), dim },
        { string.format("%d dead ends (%.0f%%)", s.deadEnds, s.systems > 0 and 100 * s.deadEnds / s.systems or 0), white },
        { string.format("%d clusters (%d-%d systems), %d cluster links", s.clusters, s.minCluster, s.maxCluster, s.clusterLinks), white },
        { string.format("Connected: %s", s.connected and "yes" or "NO"), s.connected and dim or Color(1, 0.3, 0.3, 1) },
        { "", dim },
        { string.format("Generated in %.1f ms", self.generateS * 1000), white },
        { string.format("  placement %.1f  links %.1f  clusters %.1f", st.placementS * 1000, st.linksS * 1000, st.clustersS * 1000), dim },
        { string.format("  fields %.1f  systems %.1f", st.fieldsS * 1000, st.systemsS * 1000), dim },
        { string.format("Save %.1f kB (hash %s), round trip %s", self.saveBytes / 1024, self.saveHash,
            self.saveOk and "identical" or "DIFFERS"), dim },
        { "", dim },
        { string.format("View: %s%s   Colour: %s   Systems: %s", VIEW_NAMES[self.view],
            (self.view == "side" and self.stretch ~= 1) and string.format(" (height x%d)", self.stretch) or "",
            self.color, self.points), white },
    }
    local lineH = 19
    for i, line in ipairs(lines) do self.font:draw(line[1], x, y + i * lineH, line[2]) end

    -- Links per system.
    local hy = y + (#lines + 1) * lineH + 8
    self.font:draw("Links per system", x, hy, white)
    local barTop = hy + 30
    local top = 1
    for d = 0, s.maxDegree do top = math.max(top, s.degrees[d] or 0) end
    local barW, barH = 34, 90
    for d = 1, math.max(s.maxDegree, 1) do
        local count = s.degrees[d] or 0
        local h = barH * count / top
        local bx = x + (d - 1) * (barW + 6)
        local by = barTop + barH
        Imm.Rect(bx, by - h, barW, h, d == 1 and Color(0.95, 0.55, 0.35, 0.85) or Color(0.45, 0.7, 0.95, 0.85))
        self.font:draw(tostring(d), bx + barW * 0.5 - 4, by + 16, dim)
        self.font:draw(tostring(count), bx + 2, by - h - 4, dim)
    end
    local ky = barTop + barH + 50
    self.font:draw("N seed  S size  C connection  K clustering  W wild", x, ky, dim)
    self.font:draw("D 2D/3D  V view  F colour  P system size", x, ky + lineH, dim)
    self.font:draw("arrows turn/tilt  R spin  H side view height", x, ky + 2 * lineH, dim)
end

function GalaxyTest:onRender(data)
    Application.onRender(self, data)
    if self.done or not self.graph then return end
    self:immediateUI(function()
        local W, H = self.resX, self.resY
        Imm.Rect(0, 0, W, H, Color(0.015, 0.018, 0.03, 1))
        local panel = 400
        local x0, y0, w, h = panel, 10, W - panel - 10, H - 20
        local graph = self.graph
        if self.view == "side" then
            -- Edge-on: a plane's systems on a line, a 3D galaxy's spread by their height.
            local xs, ys, zs = {}, {}, {}
            for i, s in ipairs(graph.systems) do xs[i], ys[i], zs[i] = s.x, s.y, s.z end
            local project = self:projector(xs, ys, zs, x0, y0, w, h)
            self:drawSystems(project, xs, ys, zs)
        elseif self.view == "clusters" and self.clusterLayout then
            self:drawClusters(x0, y0, w, h)
        elseif self.view == "topo" and self.layout then
            local project = self:projector(self.layout.x, self.layout.y, nil, x0, y0, w, h)
            self:drawSystems(project, self.layout.x, self.layout.y, nil)
        else
            local xs, ys, zs = {}, {}, {}
            for i, s in ipairs(graph.systems) do xs[i], ys[i], zs[i] = s.x, s.y, s.z end
            local project = self:projector(xs, ys, zs, x0, y0, w, h)
            self:drawSystems(project, xs, ys, zs)
        end
        self.titleFont:draw("Galaxy", 20, 30, Color(0.95, 0.96, 1, 1))
        self:drawStats(20, 40)
    end)
end

return GalaxyTest
