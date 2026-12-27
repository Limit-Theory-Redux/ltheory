local DrawEx = require('UI.DrawEx')
local Pipelines = require('Render.Pipelines')
local GalaxyLayout = require('Shared.Galaxy.GalaxyLayout')
local GalaxyGraph = require('Shared.Galaxy.GalaxyGraph')

-- A map of a galaxy (`Shared/Galaxy`, `GalaxyGraph`), drawn immediately (Imm, inside
-- `Application:immediateUI`) into a box on the screen.
--
-- Views:
--   map       the real positions from above; a 3D galaxy turned by `yaw` and tilted by `tilt` (0 is
--             straight above), nearer systems larger
--   side      edge-on, to see a 3D galaxy's height (`stretch` scales it)
--   topo      the topological layout (`GalaxyLayout`): links about equal, systems apart
--   clusters  the cluster graph: a node per cluster (sized by its systems), links by how many
--
-- Colours come from `options.color(system)` (r, g, b): by default each cluster's own, neighbouring
-- clusters apart. `GalaxyMap.topologyColor` colours by place in the link graph (debug colours).
-- Links are coloured by kind, those between clusters brighter, unless `options.linkColor(link)` says
-- otherwise. After a draw, `screenOf(id)` gives where a system went, for drawing overlays on the map.

-- What a system that doesn't stand out (`GalaxyMapOptions.fade`) turns to: a little over the haze's own colour,
-- as black would show as a hole in it.
local FADED = { 0.2, 0.2, 0.28 }

---@class GalaxyMapOptions
---@field view string|nil "map" (default), "side", "topo" or "clusters"
---@field color (fun(system: GalaxySystem): number, number, number)|nil
---@field linkColor (fun(link: GalaxyLink): number, number, number, number)|nil r, g, b, a; nil keeps the default
---@field points string|nil "normal" (round, with a glow), "small" or "tiny" (plain dots)
---@field yaw number|nil Radians
---@field tilt number|nil Radians from straight above (map view of a 3D galaxy)
---@field tiltFlat boolean|nil Tilt a flat galaxy's map too (a 3D view of it)
---@field fixedFit boolean|nil Fit the galaxy's whole extent, whatever the turn: the scale stays
--- the same as it turns (else it fits what is seen)
---@field stretch number|nil The side view's height scale (default 1)
---@field highlight integer|nil A system to ring (default the galaxy's start; false for none)
---@field size (fun(system: GalaxySystem): number)|nil A scale for each system's size (1: as drawn)
---@field marker (fun(system: GalaxySystem): string|nil)|nil "capital" (a dot inside a ring) or "ring"
---@field ring (fun(system: GalaxySystem): number|nil, number, number, number)|nil r, g, b, a of a wide ring
--- round the system, outside a marker's; nil for none
---@field label (fun(system: GalaxySystem): string|nil)|nil A name to write next to the system
---@field focus integer|nil A system to move the view towards (map and side views), `focusAmount` of
--- the way from the galaxy's middle (0..1, default 1), and to zoom in on by `zoom` (default 1)
---@field alpha number|nil How much of the map is drawn (0..1, default 1): to fade it in or out
---@field fade (fun(systemId: integer): number)|nil How much a system stands out (0..1): its colour turns to the
--- sky's, its ring and links go
---@field focusAt number[]|nil A point to move the view towards instead of a system: { x, y, z } in the
--- galaxy (`focus` takes the system's own)
---@field focusAmount number|nil
---@field zoom number|nil
---@field haze boolean|nil A soft glow of the galaxy behind its systems: wide faint lights over cells of
--- nearby systems, stronger the more systems a cell holds, cool at the thin rim and warm in the core
---@field nebulae boolean|nil The galaxy's nebulae (`GalaxyGraph.nebulae`) as soft clouds where they lie: map and
--- side views only
---@field glow boolean|nil A soft halo round each dot, brighter where the galaxy is dense
---@field tintLinks boolean|nil Links in their ends' colours, fainter, instead of white by kind
---@field backdrop boolean|nil Deep space behind the galaxy, filling the box: a dark gradient towards
--- the edges and a few faint distant nebulae (from the galaxy's seed). No stars of its own: the only
--- stars in the box are the systems


-- Distinct cluster colours.
local PALETTE = {
    { 0.95, 0.45, 0.35 }, { 0.35, 0.75, 0.95 }, { 0.55, 0.90, 0.40 }, { 0.95, 0.80, 0.30 },
    { 0.75, 0.50, 0.95 }, { 0.30, 0.90, 0.80 }, { 0.95, 0.55, 0.80 }, { 0.70, 0.70, 0.95 },
    { 0.95, 0.65, 0.20 }, { 0.50, 0.95, 0.65 }, { 0.40, 0.55, 0.95 }, { 0.85, 0.95, 0.45 },
}

local LINK_COLORS = {
    tree = { 0.75, 0.8, 0.9, 0.55 },
    extra = { 0.55, 0.6, 0.75, 0.4 },
    stable = { 1.0, 0.35, 0.85, 0.75 },
    between = { 0.95, 0.95, 1.0, 0.6 },
}

-- Nebulae by kind: colour, and the alpha in a blob's middle. A dark one shows as a dull brown.
local CLOUD_COLORS = {
    emission = { 0.85, 0.3, 0.45, 0.3 },
    reflection = { 0.3, 0.5, 1.0, 0.28 },
    dark = { 0.42, 0.3, 0.22, 0.3 },
}
-- How much wider a blob's light is drawn than the blob.
local CLOUD_SPREAD = 1.5

-- Dot sizes of small and tiny systems.
local DOT_SIZE = { small = 3, tiny = 2 }

---A palette entry per cluster, none the same as a neighbouring cluster's (where the palette allows).
---@param graph GalaxyGraph
---@return table<integer, integer>
local function colorClusters(graph)
    local colors = {}
    local count = #PALETTE
    for _, c in ipairs(graph.clusters) do
        local used = {}
        for _, o in ipairs(c.links) do
            if colors[o] then used[colors[o]] = true end
        end
        local pick = (c.id - 1) % count + 1
        for k = 0, count - 1 do
            local candidate = (c.id - 1 + k * 5) % count + 1
            if not used[candidate] then
                pick = candidate
                break
            end
        end
        colors[c.id] = pick
    end
    return colors
end

---@class GalaxyMap
---@field graph GalaxyGraph
local GalaxyMap = Class("GalaxyMap", function(self, graph)
    self.graph = graph
    self.clusterColors = colorClusters(graph)
    self.font = Cache.Font('Unageo-Medium', 13)
    -- Reused for every draw call: Imm copies the colour.
    self.ink = Color(1, 1, 1, 1)
    self.glow = Color(1, 1, 1, 0.35)
    -- Where each system was drawn, by id (the last draw), its size and colour there.
    self.screenX, self.screenY, self.sizes = {}, {}, {}
    self.colorR, self.colorG, self.colorB = {}, {}, {}
    self.sizeScales = {}
    self.linkR, self.linkG, self.linkB, self.linkA = {}, {}, {}, {}
end)

---Where the last draw put a system (in the cluster view: its cluster's node), or nil before a draw.
---@param id integer
---@return number|nil x, number|nil y
function GalaxyMap:screenOf(id)
    if not self.screenAll and self.lastProject then
        -- Not worked out for every system in the last draw: this one now.
        local p = self.lastPositions
        return self.lastProject(p.xs[id], p.ys[id], p.zs and p.zs[id])
    end
    return self.screenX[id], self.screenY[id]
end

---The system's cluster's colour.
---@param s GalaxySystem
---@return number r, number g, number b
function GalaxyMap:clusterColor(s)
    local c = PALETTE[self.clusterColors[s.cluster] or 1]
    return c[1], c[2], c[3]
end

---Colours by place in the link graph: orange a dead end on the hull, green a dead end, red on the
---hull, blue inside.
---@param s GalaxySystem
---@return number r, number g, number b
function GalaxyMap.topologyColor(s)
    if s.deadEnd and s.hull then return 1.0, 0.6, 0.15 end
    if s.deadEnd then return 0.35, 0.9, 0.35 end
    if s.hull then return 0.95, 0.3, 0.3 end
    return 0.35, 0.6, 1.0
end

---The topological layout, made once and settled over `run` calls.
---@return GalaxyLayout
function GalaxyMap:topology()
    if not self.layout then self.layout = GalaxyLayout(self.graph, 300) end
    return self.layout
end

---The cluster graph as a graph of its own, laid out topologically.
---@return GalaxyLayout
function GalaxyMap:clusterLayout()
    if self.clusters then return self.clusters end
    local graph = self.graph
    local cg = GalaxyGraph({ dims = 2 })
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
    self.clusters = GalaxyLayout(cg, 200)
    self.clusters:run(200)
    return self.clusters
end

---A function from galaxy coordinates to screen x, y and nearness (-0.5 far .. 0.5 near), fitting
---the points into the box.
---With `focus` ({x, y, z} of a point), the view's middle moves `focusAmount` of the way to it, and
---the scale grows by `zoom`. Returns the projection, and the same projection as numbers for the
---meshes' shader.
function GalaxyMap:projector(xs, ys, zs, x0, y0, w, h, tilt, yaw, stretch, fixedFit, focus, focusAmount, zoom)
    local cy, sy = math.cos(yaw), math.sin(yaw)
    local ct, st = math.cos(tilt), math.sin(tilt)
    -- Turned about the axis by the yaw, then tilted: screen right, screen up, towards the viewer.
    local function rot(x, y, z)
        z = (z or 0) * stretch
        local u, v = x * cy - y * sy, x * sy + y * cy
        return u, v * ct + z * st, z * ct - v * st
    end
    local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
    -- The bounds of the points listed in `fitIds` when set (the convex hull's: a turn, tilt and stretch
    -- are linear, so the hull's points hold the extremes), else of all.
    local ids = self.fitIds
    for k = 1, ids and #ids or #xs do
        local i = ids and ids[k] or k
        local u, v = rot(xs[i], ys[i], zs and zs[i])
        minX, minY, maxX, maxY = math.min(minX, u), math.min(minY, v), math.max(maxX, u), math.max(maxY, v)
    end
    local spanX, spanY = math.max(maxX - minX, 1e-6), math.max(maxY - minY, 1e-6)
    local scale = math.min(w / spanX, h / spanY) * 0.92
    local cx, cyy = 0.5 * (minX + maxX), 0.5 * (minY + maxY)
    if fixedFit and #xs > 0 then
        -- Around the points' mean, as far as the farthest point, whichever way it turns.
        local mx, my, mz = 0, 0, 0
        for i = 1, #xs do mx, my, mz = mx + xs[i], my + ys[i], mz + (zs and zs[i] or 0) end
        mx, my, mz = mx / #xs, my / #xs, mz / #xs
        local reach = 1e-6
        for i = 1, #xs do
            local dz = ((zs and zs[i] or 0) - mz) * stretch
            reach = math.max(reach, math.sqrt((xs[i] - mx) ^ 2 + (ys[i] - my) ^ 2 + dz * dz))
        end
        scale = math.min(w, h) / (2 * reach) * 0.95
        cx, cyy = rot(mx, my, mz)
        spanX, spanY = 2 * reach, 2 * reach
    end
    local depthScale = 1 / math.max(spanX, spanY)
    if focus then
        local fx, fy = rot(focus[1], focus[2], focus[3])
        local a = focusAmount or 1
        cx, cyy = cx + (fx - cx) * a, cyy + (fy - cyy) * a
    end
    scale = scale * (zoom or 1)
    -- The same projection as numbers, for the meshes' shader (`vertex/galaxymap`).
    local params = {
        cosYaw = cy, sinYaw = sy, cosTilt = ct, sinTilt = st, stretch = stretch,
        centreU = cx, centreV = cyy, scale = scale, depthScale = depthScale, x = x0 + w * 0.5, y = y0 + h * 0.5,
    }
    return function(x, y, z)
        local u, v, d = rot(x, y, z)
        return x0 + w * 0.5 + (u - cx) * scale, y0 + h * 0.5 - (v - cyy) * scale, d * depthScale
    end, params
end

-- The haze's tint by density: the thin rim's cool blue to the core's warm white.
local HAZE_COOL = { 0.32, 0.42, 0.78 }
local HAZE_WARM = { 1.0, 0.86, 0.62 }

---Sets the reused colour to r, g, b, a.
local function paint(color, r, g, b, a)
    color.r, color.g, color.b, color.a = r, g, b, a
    return color
end

---Draws the galaxy into the box.
---@param x0 number
---@param y0 number
---@param w number
---@param h number
---@param options GalaxyMapOptions|nil
function GalaxyMap:draw(x0, y0, w, h, options)
    -- Nothing spills out of the box (the haze, the backdrop's nebulae).
    ClipRect.Push(x0, y0, w, h)
    self:drawInBox(x0, y0, w, h, options or {})
    ClipRect.Pop()
end

function GalaxyMap:drawInBox(x0, y0, w, h, options)
    local view = options.view or "map"
    if options.backdrop then self:drawBackdrop(x0, y0, w, h) end
    if view == "clusters" then return self:drawClusters(x0, y0, w, h) end
    local graph = self.graph
    local n = #graph.systems
    -- The positions drawn: the topological layout's (which moves while it settles) or the systems' own,
    -- with what names them for the meshes built on them.
    local xs, ys, zs, at
    if view == "topo" then
        local layout = self:topology()
        xs, ys, at = layout.x, layout.y, layout.step
        self.fitIds = nil
    else
        -- The systems' own positions and the hull's systems, made once.
        if not self.real then
            local real = { xs = {}, ys = {}, zs = {} }
            local hull = {}
            for i, s in ipairs(graph.systems) do
                real.xs[i], real.ys[i], real.zs[i] = s.x, s.y, s.z
                if s.hull then hull[#hull + 1] = i end
            end
            self.real, self.hullIds = real, #hull >= 3 and hull or nil
        end
        xs, ys, zs, at = self.real.xs, self.real.ys, self.real.zs, "real"
        self.fitIds = self.hullIds
    end
    local tilt, stretch = 0, 1
    if view == "side" then
        tilt, stretch = math.pi / 2, options.stretch or 1
    elseif view == "map" and (graph.dims == 3 or options.tiltFlat) then
        tilt = options.tilt or math.rad(60)
    end
    local f = options.focus
    local focus = options.focusAt or (f and xs[f] and { xs[f], ys[f], zs and zs[f] }) or nil
    local project, params = self:projector(xs, ys, zs, x0, y0, w, h, tilt, options.yaw or 0, stretch,
        options.fixedFit, focus, options.focusAmount, options.zoom)
    self.fitIds = nil
    self.lastProject, self.lastPositions = project, { xs = xs, ys = ys, zs = zs }
    local ink = self.ink

    -- Each system's colour: by the colour function every draw (it may change), else the clusters', once.
    local cr, cg, cb = self.colorR, self.colorG, self.colorB
    local colorFn, fade = options.color, options.fade
    if colorFn ~= nil or fade or self.colorsFrom ~= "cluster" then
        for i, s in ipairs(graph.systems) do
            if colorFn then cr[i], cg[i], cb[i] = colorFn(s) else cr[i], cg[i], cb[i] = self:clusterColor(s) end
            if fade then
                local k = fade(i)
                cr[i] = FADED[1] + (cr[i] - FADED[1]) * k
                cg[i] = FADED[2] + (cg[i] - FADED[2]) * k
                cb[i] = FADED[3] + (cb[i] - FADED[3]) * k
            end
        end
        self.colorsFrom = (colorFn or fade) and "function" or "cluster"
    end

    -- The haze, under the links and systems.
    if options.haze then self:drawHazeMesh(xs, ys, zs, at, params) end
    if options.nebulae and at == "real" then self:drawNebulae(params) end

    -- Each link's colour and width: by kind, or tinted by its ends' colours. Worked out again when the
    -- systems' colours or the link options may have changed.
    local lr, lg, lb, la = self.linkR, self.linkG, self.linkB, self.linkA
    local linksFrom = (options.tintLinks and "tint" or "kind") .. (colorFn and "+function" or "")
    if colorFn ~= nil or fade or options.linkColor ~= nil or self.linksFrom ~= linksFrom then
        for li, link in ipairs(graph.links) do
            local ea, eb = link.a, link.b
            local r, g, b, a
            if options.linkColor then r, g, b, a = options.linkColor(link) end
            if not r and options.tintLinks and link.kind ~= "stable" then
                r, g, b = 0.5 * (cr[ea] + cr[eb]), 0.5 * (cg[ea] + cg[eb]), 0.5 * (cb[ea] + cb[eb])
                a = link.kind == "tree" and 0.5 or 0.32
            end
            if not r then
                local c = LINK_COLORS[link.kind] or LINK_COLORS.extra
                if link.kind ~= "stable" and not colorFn and graph.systems[ea].cluster ~= graph.systems[eb].cluster then
                    c = LINK_COLORS.between
                end
                r, g, b, a = c[1], c[2], c[3], c[4]
            end
            if fade then a = (a or 1) * math.min(fade(ea), fade(eb)) end
            lr[li], lg[li], lb[li], la[li] = r, g, b, a
        end
        self.linksFrom = (options.linkColor or fade) and "function" or linksFrom
    end

    -- Each system's size scale: by the size function every draw, else 1, once.
    local sizeScales = self.sizeScales
    if options.size ~= nil or self.sizesFrom ~= "one" then
        for i, s in ipairs(graph.systems) do sizeScales[i] = options.size and options.size(s) or 1 end
        self.sizesFrom = options.size and "function" or "one"
    end

    -- Where each system goes and how big, for the markers and `screenOf`: every system's with markers,
    -- else only the highlighted one's (`screenOf` works the others out when asked).
    local big = n <= 30 and 6 or (n <= 150 and 4 or 2.6)
    local dot = DOT_SIZE[options.points or "normal"]
    local screenX, screenY, sizes = self.screenX, self.screenY, self.sizes
    local highlight = options.highlight
    if highlight == nil then highlight = graph.start end
    local all = options.marker ~= nil or options.label ~= nil or options.ring ~= nil
    local function place(i)
        local s = graph.systems[i]
        local x, y, near = project(xs[i], ys[i], zs and zs[i])
        screenX[i], screenY[i] = x, y
        sizes[i] = dot and dot * sizeScales[i] or big * (0.7 + 0.6 * s.density) * (1 + 0.9 * near) * sizeScales[i]
    end
    if all then
        for i = 1, n do place(i) end
    elseif highlight and graph.systems[highlight] then
        place(highlight)
    end
    self.screenAll = all

    -- Links, halos and dots: meshes drawn with the projection's numbers.
    self:drawMeshes(xs, ys, zs, at, params, options, dot, big)

    -- Markers on top (only the highlighted system's without per-system markers).
    for i, s in ipairs(graph.systems) do
        if not all and i ~= highlight then goto continue end
        local x, y, size = screenX[i], screenY[i], sizes[i]
        if options.ring then
            local rr, rg, rb, ra = options.ring(s)
            if rr then
                local ring = math.max(size, 3) * 1.6
                local shown = (ra or 1) * (options.alpha or 1) * (fade and fade(i) or 1)
                paint(ink, rr, rg, rb, shown)
                Imm.Shape(Shape.Ring, x - ring * 3, y - ring * 3, ring * 6, ring * 6, ink, ring * 2.4)
            end
        end
        local marker = options.marker and options.marker(s)
        if i == highlight or marker then
            local ring = math.max(size, 3)
            local ma = options.alpha or 1
            Imm.Shape(Shape.Ring, x - ring * 3, y - ring * 3, ring * 6, ring * 6, paint(ink, cr[i], cg[i], cb[i], ma), ring * 2.4)
            if marker == "capital" then DrawEx.Circle(x, y, ring * 0.8, paint(ink, 1, 1, 1, ma)) end
        end
        ::continue::
    end
end

-- The glow shader (`ui/galaxymap_glow`) draws a light on a quad this share of the light's size, plus
-- this padding (pixels).
local GLOW_SHRINK = 0.6
local GLOW_PAD = 32 * GLOW_SHRINK

-- The meshes' shaders and states (`vertex/galaxymap`).
local MESH_STATES = {
    lines = { blend = BlendMode.Alpha, topology = Topology.Lines },
    dots = { blend = BlendMode.Alpha },
    glow = { blend = BlendMode.Additive },
}

---Whether two arrays hold the same `n` values.
local function same(a, b, n)
    for i = 1, n do
        if a[i] ~= b[i] then return false end
    end
    return true
end

---Copies `n` values of `a` into `b` (made if nil).
local function copy(a, n, b)
    b = b or {}
    for i = 1, n do b[i] = a[i] end
    return b
end

---The link and dot meshes at the positions `at` names, built again when the positions, a colour, an
---alpha or a size changed since the last draw.
function GalaxyMap:buildMeshes(xs, ys, zs, at)
    local graph = self.graph
    local n, nl = #graph.systems, #graph.links
    local m = self.meshes
    if m and m.at == at and same(m.cr, self.colorR, n) and same(m.cg, self.colorG, n)
        and same(m.cb, self.colorB, n) and same(m.sizes, self.sizeScales, n) and same(m.lr, self.linkR, nl)
        and same(m.lg, self.linkG, nl) and same(m.lb, self.linkB, nl) and same(m.la, self.linkA, nl) then
        return m
    end
    m = m or {}
    m.at = at
    m.cr, m.cg, m.cb = copy(self.colorR, n, m.cr), copy(self.colorG, n, m.cg), copy(self.colorB, n, m.cb)
    m.sizes = copy(self.sizeScales, n, m.sizes)
    m.lr, m.lg, m.lb, m.la = copy(self.linkR, nl, m.lr), copy(self.linkG, nl, m.lg), copy(self.linkB, nl, m.lb),
        copy(self.linkA, nl, m.la)
    local lines = Mesh.Create()
    for li, link in ipairs(graph.links) do
        local a, b = link.a, link.b
        local r, g, bl, al = m.lr[li], m.lg[li], m.lb[li], m.la[li]
        lines:addVertex(xs[a], ys[a], zs and zs[a] or 0, r, g, bl, al, 0)
        lines:addVertex(xs[b], ys[b], zs and zs[b] or 0, r, g, bl, al, 0)
        lines:addIndex(2 * li - 2)
        lines:addIndex(2 * li - 1)
    end
    local dots = Mesh.Create()
    for i, s in ipairs(graph.systems) do
        -- The corner (0/1) packed with the density and the size scale (`vertex/galaxymap`).
        local d = 2 * math.floor(s.density * 255 + 0.5)
        local k = 2 * math.floor(math.min(m.sizes[i], 255) * 64 + 0.5)
        local x, y, z = xs[i], ys[i], zs and zs[i] or 0
        local r, g, b = m.cr[i], m.cg[i], m.cb[i]
        dots:addVertex(x, y, z, r, g, b, d, k)
        dots:addVertex(x, y, z, r, g, b, d + 1, k)
        dots:addVertex(x, y, z, r, g, b, d + 1, k + 1)
        dots:addVertex(x, y, z, r, g, b, d, k + 1)
        local v = 4 * (i - 1)
        dots:addQuad(v, v + 1, v + 2, v + 3)
    end
    m.lines, m.dots = lines, dots
    self.meshes = m
    return m
end

---Fills the meshes' parameter block for one draw.
local function meshParams(pass, shader, params, area, mode, alpha, dotSize, sized, alphaBase, alphaDensity, pad,
    brightness)
    local p = pass:alloc(shader:blockType('Params'))
    p.rot.x, p.rot.y, p.rot.z, p.rot.w = params.cosYaw, params.sinYaw, params.cosTilt, params.sinTilt
    p.fit.x, p.fit.y, p.fit.z, p.fit.w = params.centreU, params.centreV, params.scale, params.stretch
    local size = Window:size()
    p.box.x, p.box.y, p.box.z, p.box.w = params.x, params.y, size.x, size.y
    p.area.x, p.area.y, p.area.z, p.area.w = area[1], area[2], pad or area[3], brightness or area[4]
    p.mode.x, p.mode.y, p.mode.z, p.mode.w = mode, 0, params.depthScale, alpha
    p.dots.x, p.dots.y, p.dots.z, p.dots.w = dotSize or 0, sized and 1 or 0, alphaBase or 1, alphaDensity or 0
end

---Draws the links, halos and dots as meshes (built when they change, drawn with the projection's
---numbers).
function GalaxyMap:drawMeshes(xs, ys, zs, at, params, options, dot, big)
    local m = self:buildMeshes(xs, ys, zs, at)
    local pass = Renderer:currentPass()
    local a = options.alpha or 1
    local area = { params.x, params.y, 0, 0 }
    local flat = Cache.Shader('galaxymap', 'ui/galaxymap_flat')
    pass:setPipeline(Pipelines.get(flat, MESH_STATES.lines))
    meshParams(pass, flat, params, area, 0, a)
    pass:drawMesh(m.lines)
    -- Halos, additive: a small dot's light 4.5 times its size, fainter where the galaxy is thin; a
    -- normal system's 4 times.
    if not dot or options.glow then
        local shader = Cache.Shader('galaxymap', 'ui/galaxymap_glow')
        pass:setPipeline(Pipelines.get(shader, MESH_STATES.glow))
        if dot then
            meshParams(pass, shader, params, area, 2, a, dot * 2.25 * GLOW_SHRINK, false, 0.22, 0.35, GLOW_PAD)
        else
            meshParams(pass, shader, params, area, 2, a, big * 2 * GLOW_SHRINK, true, 0.8, 0, GLOW_PAD)
        end
        pass:drawMesh(m.dots)
    end
    local shader = Cache.Shader('galaxymap', 'ui/galaxymap_dot')
    pass:setPipeline(Pipelines.get(shader, MESH_STATES.dots))
    -- Dots: a small dot a disc its size across; a normal system's a disc of its size's radius, twice as
    -- bright.
    if dot then
        meshParams(pass, shader, params, area, 1, a, dot * 0.5 / 0.75, false, 1, 0, 0, 1)
    else
        meshParams(pass, shader, params, area, 1, a, big / 0.75, true, 0.8, 0, 0, 2)
    end
    pass:drawMesh(m.dots)
end

---The haze's cells: systems gathered into cells about two links wide, each { x, y, z (the middle),
---count, density (sum) }. One light a cell, not a system: a few hundred for a thousand systems, the
---core strongest, the arms faint, the thin rim hardly.
function GalaxyMap:hazeCells(xs, ys, zs)
    local graph = self.graph
    local size = 2 * (graph.medianLink > 0 and graph.medianLink or 1)
    local cells, list = {}, {}
    for i, s in ipairs(graph.systems) do
        local key = (math.floor(xs[i] / size) + 2048) * 4096 + (math.floor(ys[i] / size) + 2048)
        if zs then key = key * 64 + (math.floor(zs[i] / size) + 32) end
        local c = cells[key]
        if not c then
            c = { 0, 0, 0, 0, 0 }
            cells[key] = c
            list[#list + 1] = c
        end
        c[1], c[2], c[3], c[4], c[5] = c[1] + xs[i], c[2] + ys[i], c[3] + (zs and zs[i] or 0), c[4] + 1, c[5] + s.density
    end
    return list
end

---Adds a soft round light to a mesh of them (`drawLights`): at a place in the galaxy, of a colour, an alpha in the
---middle, and as wide as `scale` times what the mesh is drawn at.
local function addLight(mesh, i, x, y, z, r, g, b, alpha, scale)
    -- Alpha in the density's place, size scale in its own (`vertex/galaxymap`).
    local qa = 2 * math.floor(alpha * 255 + 0.5)
    local qs = 2 * math.floor(scale * 64 + 0.5)
    mesh:addVertex(x, y, z, r, g, b, qa, qs)
    mesh:addVertex(x, y, z, r, g, b, qa + 1, qs)
    mesh:addVertex(x, y, z, r, g, b, qa + 1, qs + 1)
    mesh:addVertex(x, y, z, r, g, b, qa, qs + 1)
    local v = 4 * (i - 1)
    mesh:addQuad(v, v + 1, v + 2, v + 3)
end

---Draws a mesh of lights, each `reach` light years across at a scale of 1.
local function drawLights(mesh, params, reach)
    local pass = Renderer:currentPass()
    local shader = Cache.Shader('galaxymap', 'ui/galaxymap_haze')
    pass:setPipeline(Pipelines.get(shader, MESH_STATES.glow))
    meshParams(pass, shader, params, { 0, 0, 0, 0 }, 2, 1, 0.5 * reach * params.scale * GLOW_SHRINK, false, 0, 1,
        GLOW_PAD)
    pass:drawMesh(mesh)
end

---The galaxy's nebulae: each blob a soft light of its nebula's colour, wider than the blob, since a light fades
---toward its edge.
function GalaxyMap:drawNebulae(params)
    local graph = self.graph
    if #graph.nebulae == 0 then return end
    local across = 2 * (graph.medianLink > 0 and graph.medianLink or 1)
    if not self.nebulaMesh then
        local mesh, i = Mesh.Create(), 0
        for _, nebula in ipairs(graph.nebulae) do
            local c = CLOUD_COLORS[nebula.kind] or CLOUD_COLORS.emission
            for _, b in ipairs(nebula.blobs) do
                i = i + 1
                addLight(mesh, i, nebula.x + b.x, nebula.y + b.y, nebula.z + b.z, c[1], c[2], c[3], c[4],
                    math.min(7, 2 * b.r * CLOUD_SPREAD / across))
            end
        end
        self.nebulaMesh = mesh
    end
    drawLights(self.nebulaMesh, params, across)
end

---The haze as one mesh of cell lights, at the positions `at` names: each cell's light at its middle,
---tinted by its density, the thin rim's cool blue to the core's warm white, stronger and wider the
---more systems it holds.
function GalaxyMap:drawHazeMesh(xs, ys, zs, at, params)
    local graph = self.graph
    local m = self.hazeMeshes
    if not m or m.at ~= at then
        local mesh = Mesh.Create()
        for i, c in ipairs(self:hazeCells(xs, ys, zs)) do
            local k = c[4]
            local d = math.sqrt(c[5] / k)
            local r = HAZE_COOL[1] + (HAZE_WARM[1] - HAZE_COOL[1]) * d
            local g = HAZE_COOL[2] + (HAZE_WARM[2] - HAZE_COOL[2]) * d
            local b = HAZE_COOL[3] + (HAZE_WARM[3] - HAZE_COOL[3]) * d
            addLight(mesh, i, c[1] / k, c[2] / k, c[3] / k, r, g, b, math.min(0.45, 0.07 + 0.05 * k),
                1 + 0.12 * math.sqrt(k))
        end
        m = { mesh = mesh, at = at }
        self.hazeMeshes = m
    end
    -- A cell's light reaches about three links (more for a full cell).
    drawLights(m.mesh, params, 3.2 * (graph.medianLink > 0 and graph.medianLink or 1))
end

-- The clouds' ring fans: points round the circle, and the rings' radii and alphas (of the middle's),
-- a smooth fall from the middle to nothing at the edge.
local CLOUD_SIDES = 32
local CLOUD_RINGS = { { 0.3, 0.7 }, { 0.6, 0.3 }, { 1.0, 0 } }

-- Distant nebulae's tints: violet, teal, rose, deep blue.
local NEBULA_TINTS = { { 0.45, 0.25, 0.7 }, { 0.15, 0.5, 0.55 }, { 0.6, 0.22, 0.38 }, { 0.2, 0.3, 0.75 } }

-- The projection's numbers for meshes drawn in box units (the clouds): unused but the block's.
local CLOUD_PARAMS = {
    cosYaw = 1, sinYaw = 0, cosTilt = 1, sinTilt = 0, stretch = 1,
    centreU = 0, centreV = 0, scale = 1, depthScale = 0, x = 0, y = 0,
}

---A mesh of soft round clouds, each { u, v (middle, box units), radius (of the box's larger side),
---colour, alpha in the middle }: ring fans whose alpha falls smoothly to nothing at the edge.
function GalaxyMap:cloudMesh(clouds)
    local mesh = Mesh.Create()
    local base = 0
    for _, c in ipairs(clouds) do
        local u, v, radius, color, alpha = c[1], c[2], c[3], c[4], c[5]
        mesh:addVertex(u, v, alpha, color[1], color[2], color[3], 0, 0)
        for _, ring in ipairs(CLOUD_RINGS) do
            for k = 0, CLOUD_SIDES - 1 do
                local t = k / CLOUD_SIDES * 2 * math.pi
                mesh:addVertex(u, v, alpha * ring[2], color[1], color[2], color[3],
                    math.cos(t) * radius * ring[1], math.sin(t) * radius * ring[1])
            end
        end
        -- The middle to the first ring, then each ring to the next.
        for k = 0, CLOUD_SIDES - 1 do
            local k2 = (k + 1) % CLOUD_SIDES
            mesh:addTri(base, base + 1 + k, base + 1 + k2)
        end
        for r = 0, #CLOUD_RINGS - 2 do
            local inner, outer = base + 1 + r * CLOUD_SIDES, base + 1 + (r + 1) * CLOUD_SIDES
            for k = 0, CLOUD_SIDES - 1 do
                local k2 = (k + 1) % CLOUD_SIDES
                mesh:addQuad(inner + k, outer + k, outer + k2, inner + k2)
            end
        end
        base = base + 1 + #CLOUD_RINGS * CLOUD_SIDES
    end
    return mesh
end

---Deep space filling the box: its nebulae are made once, from the galaxy's seed, in box units (0..1).
function GalaxyMap:drawBackdrop(x0, y0, w, h)
    if not self.backdrop then
        local rng = RNG.Create((self.graph.seed or 1) + 7919)
        -- A dim blue light in the middle (darker towards the edges), and three broad clouds round it behind
        -- the galaxy, each its own tint: one mesh.
        local clouds = { { 0.5, 0.5, 0.55, { 0.1, 0.13, 0.26 }, 0.28 } }
        local first = rng:getInt(1, #NEBULA_TINTS)
        for i = 1, 3 do
            local t = NEBULA_TINTS[(first + i - 2) % #NEBULA_TINTS + 1]
            clouds[#clouds + 1] = { 0.5 + rng:getUniformRange(-0.24, 0.24), 0.5 + rng:getUniformRange(-0.2, 0.2),
                0.28 + 0.14 * rng:getUniform(), t, 0.14 + 0.06 * rng:getUniform() }
        end
        self.backdrop = self:cloudMesh(clouds)
    end
    Imm.Rect(x0, y0, w, h, paint(self.ink, 0.008, 0.01, 0.022, 1))
    local pass = Renderer:currentPass()
    local shader = Cache.Shader('galaxymap', 'ui/galaxymap_flat')
    pass:setPipeline(Pipelines.get(shader, MESH_STATES.dots))
    meshParams(pass, shader, CLOUD_PARAMS, { x0, y0, w, h }, 3, 1)
    pass:drawMesh(self.backdrop)
end

---Draws the cluster graph into the box.
function GalaxyMap:drawClusters(x0, y0, w, h)
    local graph, layout = self.graph, self:clusterLayout()
    local project = self:projector(layout.x, layout.y, nil, x0, y0, w, h, 0, 0, 1)
    local ink, glow = self.ink, self.glow
    local most = 1
    for _, cl in ipairs(graph.clusterLinks) do most = math.max(most, #cl.links) end
    for _, cl in ipairs(graph.clusterLinks) do
        local ax, ay = project(layout.x[cl.a], layout.y[cl.a])
        local bx, by = project(layout.x[cl.b], layout.y[cl.b])
        local c = LINK_COLORS.tree
        for _, li in ipairs(cl.links) do
            if graph.links[li].kind == "stable" then c = LINK_COLORS.stable end
        end
        Imm.Line(ax, ay, bx, by, paint(ink, c[1], c[2], c[3], c[4]), 1 + 3 * #cl.links / most)
    end
    for _, c in ipairs(graph.clusters) do
        local x, y = project(layout.x[c.id], layout.y[c.id])
        for _, id in ipairs(c.systems) do self.screenX[id], self.screenY[id] = x, y end
        local col = PALETTE[self.clusterColors[c.id] or 1]
        local r = 4 + 1.6 * math.sqrt(#c.systems)
        DrawEx.PointGlow(x, y, r * 3, paint(glow, col[1], col[2], col[3], 0.35))
        DrawEx.Circle(x, y, r, paint(ink, col[1], col[2], col[3], 1))
        local label = c.name and string.format("%s %d", c.name, #c.systems) or tostring(#c.systems)
        self.font:draw(label, x + r + 3, y - r, paint(ink, 0.9, 0.92, 1, 0.85))
    end
end

return GalaxyMap
