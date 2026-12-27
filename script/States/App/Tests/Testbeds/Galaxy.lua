-- Galaxy testbed: generates a galaxy from a galaxy ruleset (`Shared/Galaxy`) and draws it with the
-- galaxy map (`UI/GalaxyMap`): systems coloured by cluster (or by a field), links by kind, a side
-- view, a topological view and the cluster graph, and the galaxy's numbers (links per system, dead
-- ends, clusters, generation time).
--
--   LTHEORY_MUTE=1 ./bin/ltr Testbeds/Galaxy
--
-- Keys: N new seed, S size, C connection, K clustering, W stable wormholes, D 2D/3D, V view (map,
-- topological, clusters, side), F colour (cluster, topology, density, habitability, danger,
-- resources, ruleset, region), P system size (normal, small, tiny: links show better), left/right turn a 3D
-- galaxy, up/down tilt it, R turns it on its own, H stretches its height in the side view, G the
-- galaxy's haze, glowing dots and deep space behind.
--
-- Environment (all optional):
--   LTHEORY_GALAXY_SEED        the seed (default 1)
--   LTHEORY_GALAXY_RULESET     a galaxy ruleset of `Config.Gen.Rulesets.Galaxies` (default StandardGalaxy)
--   LTHEORY_GALAXY_SIZE        Single, Small, Normal or Huge (`GalaxySettings.sizes`)
--   LTHEORY_GALAXY_COUNT       an exact number of systems instead
--   LTHEORY_GALAXY_CONNECTION  Sparse, Normal or Dense
--   LTHEORY_GALAXY_CLUSTERING  Low, Normal or High
--   LTHEORY_GALAXY_WORMHOLES   None, Few, Normal or Many stable wormholes
--   LTHEORY_GALAXY_DIMS        2 or 3
--   LTHEORY_GALAXY_SHAPE       force a shape (Enums.Gen.GalaxyShapes)
--   LTHEORY_GALAXY_VIEW        map, topo, clusters or side (edge-on, to see a 3D galaxy's height)
--   LTHEORY_GALAXY_COLOR       cluster, topology (orange a dead end on the hull, green a dead end, red
--                              on the hull, blue inside), density, habitability, danger,
--                              resource:<kind>, ruleset, region
--   LTHEORY_GALAXY_YAW         a 3D galaxy's turn, degrees (default 30)
--   LTHEORY_GALAXY_TILT        a 3D galaxy's tilt from straight above, degrees (default 60)
--   LTHEORY_GALAXY_POINTS      normal, small or tiny: how large systems are drawn
--   LTHEORY_GALAXY_STRETCH     the side view's height stretch (default 1: true scale)
--   LTHEORY_GALAXY_PRETTY      1 for the galaxy's haze, glowing dots and deep space behind (G)
--   LTHEORY_GALAXY_DENSITY     the placement's density weight (0 even, 1 following the density)
--   LTHEORY_GALAXY_BENCH       sizes to time (e.g. "100,1000"), logged, then quits
-- Design: doc/script/galaxy.md

local Application = require('States.Application')
local Galaxy = require('Shared.Galaxy')
local GalaxyMap = require('UI.GalaxyMap')
local GalaxySettings = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
local Rulesets = require('Config.Gen.Rulesets')

---@class GalaxyTestbed: Application
local GalaxyTest = Subclass("GalaxyTestbed", Application)

local VIEWS = { "map", "topo", "clusters", "side" }
local VIEW_NAMES = { map = "Map", topo = "Topological", clusters = "Cluster graph", side = "Side" }
local POINT_SIZES = { "normal", "small", "tiny" }
local STRETCHES = { 1, 3, 6 }
local SIZES = { "Single", "Small", "Normal", "Huge" }
local CONNECTIONS = { "Sparse", "Normal", "Dense" }
local CLUSTERINGS = { "Low", "Normal", "High" }
local WORMHOLES = { "None", "Few", "Normal", "Many" }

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
        stableWormholes = os.getenv('LTHEORY_GALAXY_WORMHOLES') or "Normal",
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
    self.pretty = os.getenv('LTHEORY_GALAXY_PRETTY') == "1"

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
    local weight = tonumber(os.getenv('LTHEORY_GALAXY_DENSITY'))
    if weight then
        ruleset.galaxy.placement = ruleset.galaxy.placement or {}
        ruleset.galaxy.placement.densityWeight = { type = Enums.Gen.Rule.Fixed, value = weight }
    end
    return ruleset
end

---A value as Lua source, table keys sorted: the same data gives the same text.
---@param v any
---@param out string[]|nil
---@return string
local function writeText(v, out)
    local top = out == nil
    out = out or {}
    local t = type(v)
    if t == "number" then
        out[#out + 1] = (v == math.floor(v) and math.abs(v) < 2 ^ 53) and string.format("%d", v) or string.format("%.17g", v)
    elseif t == "string" then
        out[#out + 1] = string.format("%q", v)
    elseif t == "boolean" then
        out[#out + 1] = tostring(v)
    elseif t == "table" then
        out[#out + 1] = "{"
        local n = #v
        for i = 1, n do
            writeText(v[i], out)
            out[#out + 1] = ","
        end
        local keys = {}
        for k in pairs(v) do
            if not (type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)) then keys[#keys + 1] = k end
        end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        for _, k in ipairs(keys) do
            if type(k) == "string" and k:match("^[%a_][%w_]*$") then
                out[#out + 1] = k
            else
                out[#out + 1] = "["
                writeText(k, out)
                out[#out + 1] = "]"
            end
            out[#out + 1] = "="
            writeText(v[k], out)
            out[#out + 1] = ","
        end
        out[#out + 1] = "}"
    else
        out[#out + 1] = "nil"
    end
    return top and table.concat(out) or ""
end

function GalaxyTest:generate()
    local clock = TimeStamp.Now()
    self.graph = Galaxy.Generator.generate(self:ruleset(), self.seed)
    self.generateS = clock:getElapsed()
    -- Round trip through the saved form, as a game would load it.
    clock = TimeStamp.Now()
    local data = self.graph:toData()
    local loaded = Galaxy.Graph.fromData(data)
    self.saveS = clock:getElapsed()
    -- As a save's text: Lua source of the data.
    local text = "return " .. writeText(data)
    self.saveBytes = #text
    self.saveOk = "return " .. writeText(loaded:toData()) == text
    -- The save's hash: the same seed and settings give the same one in every run.
    self.saveHash = string.format("%08x", Hash.FNVStr32(text))
    self.summary = self.graph:summary()
    self.map = GalaxyMap(self.graph)
    local s, st = self.summary, self.graph.stats
    Log.Info("Galaxy: seed %d %s %s %dD: %d systems, %d links (%d tree, %d extra, %d stable), %d dead ends, %d clusters (%d-%d), %d cluster links, connected %s",
        self.seed, self.graph.ruleset, self.graph.shape, self.graph.dims, s.systems, s.links, s.kinds.tree, s.kinds.extra,
        s.kinds.stable, s.deadEnds, s.clusters, s.minCluster, s.maxCluster, s.clusterLinks, tostring(s.connected))
    Log.Info("Galaxy:   %d candidates, %d hull systems", st.candidates or 0, s.hull)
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

---The colourings to cycle through: the fixed ones and one per resource kind.
function GalaxyTest:colorModes()
    local modes = { "cluster", "topology", "density", "habitability", "danger" }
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
        self.settings.stableWormholes = cycle(WORMHOLES, self.settings.stableWormholes)
        regenerate = true
    end
    if Input:isPressed(Button.KeyboardD) then
        self.settings.dimensions = self.graph.dims == 3 and 2 or 3
        regenerate = true
    end
    if Input:isPressed(Button.KeyboardV) then self.view = cycle(VIEWS, self.view) end
    if Input:isPressed(Button.KeyboardP) then self.points = cycle(POINT_SIZES, self.points) end
    if Input:isPressed(Button.KeyboardH) then self.stretch = cycle(STRETCHES, self.stretch) end
    if Input:isPressed(Button.KeyboardG) then self.pretty = not self.pretty end
    if Input:isPressed(Button.KeyboardF) then
        self.color = cycle(self:colorModes(), self.color)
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
    if self.view == "topo" and self.map then
        self.map:topology():run(self.captureMode and 300 or 15)
    end
end

---The colour function for the current colouring (nil: the map's cluster colours).
function GalaxyTest:colorFunction()
    local mode = self.color
    if mode == "topology" then return GalaxyMap.topologyColor end
    if mode == "density" then return function(s) return ramp(s.density) end end
    if mode == "habitability" then return function(s) return ramp(s.habitability) end end
    if mode == "danger" then return function(s) return ramp(s.danger) end end
    if mode:find("^resource:") then
        local kind = mode:sub(10)
        return function(s) return ramp(s.resources[kind] or 0) end
    end
    if mode == "ruleset" or mode == "region" then
        local colors = mode == "ruleset" and RULESET_COLORS or REGION_COLORS
        local key = mode == "ruleset" and "ruleset" or "region"
        return function(s)
            local c = colors[s[key]] or { 0.7, 0.7, 0.7 }
            return c[1], c[2], c[3]
        end
    end
    return nil
end

function GalaxyTest:drawStats(x, y)
    local graph, s, st = self.graph, self.summary, self.graph.stats
    local white, dim = Color(0.92, 0.94, 1, 1), Color(0.6, 0.65, 0.75, 1)
    local lines = {
        { string.format("%s  seed %d", graph.ruleset, self.seed), white },
        { graph.dims == 3 and string.format("%s, 3D, radius %.0f ly, thickness %.0f ly", graph.shape, graph.radius,
            graph.radius * graph.thickness) or string.format("%s, 2D, radius %.0f ly", graph.shape, graph.radius), dim },
        { string.format("Size %s  Connection %s  Clustering %s  Wormholes %s",
            self.settings.count and tostring(self.settings.count) or self.settings.size,
            self.settings.connection, self.settings.clustering, self.settings.stableWormholes), dim },
        { "", dim },
        { string.format("%d systems, %d links (%.2f per system)", s.systems, s.links, s.meanDegree), white },
        { string.format("  %d tree, %d extra, %d stable", s.kinds.tree, s.kinds.extra, s.kinds.stable), dim },
        { string.format("%d dead ends (%.0f%%), %d on the hull", s.deadEnds,
            s.systems > 0 and 100 * s.deadEnds / s.systems or 0, s.hull), white },
        { string.format("%d clusters (%d-%d systems), %d cluster links", s.clusters, s.minCluster, s.maxCluster, s.clusterLinks), white },
        { string.format("Connected: %s", s.connected and "yes" or "NO"), s.connected and dim or Color(1, 0.3, 0.3, 1) },
        { "", dim },
        { string.format("Generated in %.1f ms (%d candidates)", self.generateS * 1000, st.candidates or 0), white },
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
    self.font:draw("N seed  S size  C connection  K clustering  W wormholes", x, ky, dim)
    self.font:draw("D 2D/3D  V view  F colour  P system size", x, ky + lineH, dim)
    self.font:draw("arrows turn/tilt  R spin  H side view height", x, ky + 2 * lineH, dim)
end

---The map's draw time (the Lua side, issuing the draw calls), logged as a mean every 120 frames
---after the first 30.
---@param seconds number
function GalaxyTest:timeDraw(seconds)
    self.drawFrames = (self.drawFrames or 0) + 1
    if self.drawFrames <= 30 then return end
    self.drawSum = (self.drawSum or 0) + seconds
    self.drawWorst = math.max(self.drawWorst or 0, seconds)
    if (self.drawFrames - 30) % 120 == 0 then
        Log.Info("Galaxy draw: %d systems, view %s, pretty %s: mean %.2f ms, worst %.2f ms (120 frames)",
            #self.graph.systems, self.view, tostring(self.pretty),
            self.drawSum / 120 * 1000, self.drawWorst * 1000)
        self.drawSum, self.drawWorst = 0, 0
    end
end

function GalaxyTest:onRender(data)
    Application.onRender(self, data)
    if self.done or not self.graph then return end
    self:immediateUI(function()
        local W, H = self.resX, self.resY
        Imm.Rect(0, 0, W, H, Color(0.015, 0.018, 0.03, 1))
        local panel = 400
        local x0, y0, w, h = panel, 10, W - panel - 10, H - 20
        local clock = TimeStamp.Now()
        self.map:draw(x0, y0, w, h, {
            view = self.view, color = self:colorFunction(), points = self.points,
            yaw = self.yaw, tilt = self.tilt, stretch = self.stretch,
            haze = self.pretty, glow = self.pretty, backdrop = self.pretty, tintLinks = self.pretty,
        })
        self:timeDraw(clock:getElapsed())
        self.titleFont:draw("Galaxy", 20, 30, Color(0.95, 0.96, 1, 1))
        self:drawStats(20, 40)
    end)
end

return GalaxyTest
