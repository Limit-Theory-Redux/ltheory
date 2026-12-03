local DrawEx = require('UI.DrawEx')
local Pipelines = require('Render.Pipelines')
local GalaxyLayout = require('Shared.Galaxy.GalaxyLayout')
local GalaxyGraph = require('Shared.Galaxy.GalaxyGraph')

-- A map of a galaxy (`Shared/Galaxy`, `GalaxyGraph`), drawn immediately (Imm, inside
-- `Application:immediateUI`) into a box on the screen. One renderer for every galaxy map: the
-- galaxy testbed, the loading screen's history timelapse, the game's maps.
--
-- Views:
--   map       the real positions from above; a 3D galaxy turned by `yaw` and tilted by `tilt` (0 is
--             straight above), nearer systems larger
--   side      edge-on, to see a 3D galaxy's height (`stretch` scales it)
--   topo      the topological layout (`GalaxyLayout`): links about equal, systems apart
--   clusters  the cluster graph: a node per cluster (sized by its systems), links by how many
--
-- Colours come from `options.color(system)` (r, g, b): by default each cluster's own, neighbouring
-- clusters apart. `GalaxyMap.topologyColor` colours by place in the link graph (Cornflakes's debug
-- colours). Links are coloured by kind, those between clusters brighter, unless
-- `options.linkColor(link)` says otherwise. After a draw, `screenOf(id)` gives where a system went, for
-- drawing overlays on the map.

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
---@field labels boolean|nil Cluster names in the cluster view
---@field size (fun(system: GalaxySystem): number)|nil A scale for each system's size (1: as drawn)
---@field marker (fun(system: GalaxySystem): string|nil)|nil "capital" (a dot inside a ring) or "ring"
---@field ring (fun(system: GalaxySystem): number|nil, number, number, number)|nil r, g, b, a of a wide ring
--- round the system, outside a marker's; nil for none
---@field label (fun(system: GalaxySystem): string|nil)|nil A name to write next to the system
---@field focus integer|nil A system to move the view towards (map and side views), `focusAmount` of
--- the way from the galaxy's middle (0..1, default 1), and to zoom in on by `zoom` (default 1)
---@field focusAmount number|nil
---@field zoom number|nil
---@field haze boolean|nil A soft glow of the galaxy behind its systems: wide faint lights over cells of
--- nearby systems, stronger the more systems a cell holds, cool at the thin rim and warm in the core
---@field hazeColor (fun(system: GalaxySystem): number, number, number)|nil The haze's colour round a
--- system instead (a faction's, say, for territory)
---@field glow boolean|nil A soft halo round each dot, brighter where the galaxy is dense
---@field tintLinks boolean|nil Links in their ends' colours, fainter, instead of white by kind
---@field immediate boolean|nil Draw links and systems one by one even where meshes could (for comparing)
---@field backdrop boolean|nil Deep space behind the galaxy, filling the box: a dark gradient towards
--- the edges, a few faint distant nebulae and a field of tiny stars (from the galaxy's seed) that
--- shift a little as the galaxy turns


-- Distinct cluster colours.
local PALETTE = {
    { 0.95, 0.45, 0.35 }, { 0.35, 0.75, 0.95 }, { 0.55, 0.90, 0.40 }, { 0.95, 0.80, 0.30 },
    { 0.75, 0.50, 0.95 }, { 0.30, 0.90, 0.80 }, { 0.95, 0.55, 0.80 }, { 0.70, 0.70, 0.95 },
    { 0.95, 0.65, 0.20 }, { 0.50, 0.95, 0.65 }, { 0.40, 0.55, 0.95 }, { 0.85, 0.95, 0.45 },
}

local LINK_COLORS = {
    tree = { 0.75, 0.8, 0.9, 0.55 },
    extra = { 0.55, 0.6, 0.75, 0.4 },
    wild = { 1.0, 0.35, 0.85, 0.75 },
    between = { 0.95, 0.95, 1.0, 0.6 },
}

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
    self.linkR, self.linkG, self.linkB, self.linkA, self.linkW = {}, {}, {}, {}, {}
end)

GalaxyMap.PALETTE = PALETTE
GalaxyMap.colorClusters = colorClusters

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
---the scale grows by `zoom`. Returns the projection, its scale (pixels per galaxy unit), and the same
---projection as numbers for the meshes' shader.
function GalaxyMap:projector(xs, ys, zs, x0, y0, w, h, tilt, yaw, stretch, fixedFit, focus, focusAmount, zoom)
    local cy, sy = math.cos(yaw), math.sin(yaw)
    local ct, st = math.cos(tilt), math.sin(tilt)
    -- Turned about the axis by the yaw, then tilted: screen right, screen up, towards the viewer.
    local function rot(x, y, z)
        z = (z or 0) * stretch
        if tilt == 0 then return x, y, 0 end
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
        turned = tilt ~= 0, cosYaw = cy, sinYaw = sy, cosTilt = ct, sinTilt = st, stretch = stretch,
        centreU = cx, centreV = cyy, scale = scale, depthScale = depthScale, x = x0 + w * 0.5, y = y0 + h * 0.5,
    }
    return function(x, y, z)
        local u, v, d = rot(x, y, z)
        return x0 + w * 0.5 + (u - cx) * scale, y0 + h * 0.5 - (v - cyy) * scale, d * depthScale
    end, scale, params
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
    if options.backdrop then self:drawBackdrop(x0, y0, w, h, options.yaw or 0) end
    if view == "clusters" then return self:drawClusters(x0, y0, w, h, options) end
    local graph = self.graph
    local n = #graph.systems
    local xs, ys, zs
    if view == "topo" then
        local layout = self:topology()
        xs, ys = layout.x, layout.y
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
        xs, ys, zs = self.real.xs, self.real.ys, self.real.zs
        self.fitIds = self.hullIds
    end
    local tilt, stretch = 0, 1
    if view == "side" then
        tilt, stretch = math.pi / 2, options.stretch or 1
    elseif view == "map" and (graph.dims == 3 or options.tiltFlat) then
        tilt = options.tilt or math.rad(60)
    end
    local f = options.focus
    local focus = f and xs[f] and { xs[f], ys[f], zs and zs[f] } or nil
    local project, scale, params = self:projector(xs, ys, zs, x0, y0, w, h, tilt, options.yaw or 0, stretch,
        options.fixedFit, focus, options.focusAmount, options.zoom)
    self.fitIds = nil
    self.lastProject, self.lastPositions = project, { xs = xs, ys = ys, zs = zs }
    local ink, glow = self.ink, self.glow

    -- Each system's colour: by the colour function every draw (it may change), else the clusters', once.
    local cr, cg, cb = self.colorR, self.colorG, self.colorB
    local colorFn = options.color
    local colorsNew = colorFn ~= nil or self.colorsFrom ~= "cluster"
    if colorsNew then
        for i, s in ipairs(graph.systems) do
            if colorFn then cr[i], cg[i], cb[i] = colorFn(s) else cr[i], cg[i], cb[i] = self:clusterColor(s) end
        end
        self.colorsFrom = colorFn and "function" or "cluster"
    end

    -- The haze, under the links and systems.
    local meshes = (view == "map" or view == "side") and not options.immediate
    if options.haze then
        if meshes then self:drawHazeMesh(params, options) else self:drawHaze(xs, ys, zs, project, scale, options) end
    end

    -- Each link's colour and width: by kind, or tinted by its ends' colours. Worked out again when the
    -- systems' colours or the link options may have changed.
    local lr, lg, lb, la, lw = self.linkR, self.linkG, self.linkB, self.linkA, self.linkW
    local linksFrom = (options.tintLinks and "tint" or "kind") .. (colorFn and "+function" or "")
    local linksNew = colorsNew or options.linkColor ~= nil or self.linksFrom ~= linksFrom
    if linksNew then
        for li, link in ipairs(graph.links) do
            local ea, eb = link.a, link.b
            local r, g, b, a
            if options.linkColor then r, g, b, a = options.linkColor(link) end
            if not r and options.tintLinks and link.kind ~= "wild" then
                r, g, b = 0.5 * (cr[ea] + cr[eb]), 0.5 * (cg[ea] + cg[eb]), 0.5 * (cb[ea] + cb[eb])
                a = link.kind == "tree" and 0.5 or 0.32
            end
            if not r then
                local c = LINK_COLORS[link.kind] or LINK_COLORS.extra
                if link.kind ~= "wild" and not colorFn and graph.systems[ea].cluster ~= graph.systems[eb].cluster then
                    c = LINK_COLORS.between
                end
                r, g, b, a = c[1], c[2], c[3], c[4]
            end
            lr[li], lg[li], lb[li], la[li], lw[li] = r, g, b, a, link.kind == "wild" and 1.5 or 1.2
        end
        self.linksFrom = options.linkColor and "function" or linksFrom
    end

    -- Each system's size scale: by the size function every draw, else 1, once.
    local sizeScales = self.sizeScales
    local sizesNew = options.size ~= nil or self.sizesFrom ~= "one"
    if sizesNew then
        for i, s in ipairs(graph.systems) do sizeScales[i] = options.size and options.size(s) or 1 end
        self.sizesFrom = options.size and "function" or "one"
    end

    -- Where each system goes and how big: for the markers, labels and `screenOf`, and to draw them one by
    -- one. Drawn as meshes without markers or labels, only the highlighted system's (`screenOf` works the
    -- others out when asked).
    local big = n <= 30 and 6 or (n <= 150 and 4 or 2.6)
    local dot = DOT_SIZE[options.points or "normal"]
    local screenX, screenY, sizes = self.screenX, self.screenY, self.sizes
    local highlight = options.highlight
    if highlight == nil then highlight = graph.start end
    local all = not meshes or options.marker ~= nil or options.label ~= nil or options.ring ~= nil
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

    -- Links, halos and dots: as meshes drawn with the projection's numbers where the positions are the
    -- systems' own (map and side views), else one by one.
    if meshes then
        self:drawMeshes(params, options, dot, big, colorsNew or linksNew or sizesNew)
    else
        for li, link in ipairs(graph.links) do
            local ea, eb = link.a, link.b
            local ax, ay = project(xs[ea], ys[ea], zs and zs[ea])
            local bx, by = project(xs[eb], ys[eb], zs and zs[eb])
            Imm.Line(ax, ay, bx, by, paint(ink, lr[li], lg[li], lb[li], la[li]), lw[li])
        end
        -- All the halos (additive) and then all the dots (alpha), so that each draws in one batch.
        if not dot or options.glow then
            for i, s in ipairs(graph.systems) do
                if dot then
                    DrawEx.PointGlow(screenX[i], screenY[i], sizes[i] * 4.5, paint(glow, cr[i], cg[i], cb[i], 0.22 + 0.35 * s.density))
                else
                    DrawEx.PointGlow(screenX[i], screenY[i], sizes[i] * 4, paint(glow, cr[i], cg[i], cb[i], 0.35))
                end
            end
        end
        for i = 1, n do
            local d, x, y = sizes[i], screenX[i], screenY[i]
            if dot then
                Imm.Rect(x - 0.5 * d, y - 0.5 * d, d, d, paint(ink, cr[i], cg[i], cb[i], 1))
            else
                DrawEx.Circle(x, y, d, paint(ink, cr[i], cg[i], cb[i], 1))
            end
        end
    end

    -- Markers and labels on top (only the highlighted system without per-system markers or labels).
    for i, s in ipairs(graph.systems) do
        if not all and i ~= highlight then goto continue end
        local x, y, size = screenX[i], screenY[i], sizes[i]
        if options.ring then
            local rr, rg, rb, ra = options.ring(s)
            if rr then
                local ring = math.max(size, 3) * 1.6
                Imm.Shape(Shape.Ring, x - ring * 3, y - ring * 3, ring * 6, ring * 6, paint(ink, rr, rg, rb, ra or 1), ring * 2.4)
            end
        end
        local marker = options.marker and options.marker(s)
        if i == highlight or marker then
            local ring = math.max(size, 3)
            Imm.Shape(Shape.Ring, x - ring * 3, y - ring * 3, ring * 6, ring * 6, paint(ink, cr[i], cg[i], cb[i], 1), ring * 2.4)
            if marker == "capital" then DrawEx.Circle(x, y, ring * 0.8, paint(ink, 1, 1, 1, 1)) end
        end
        local label = options.label and options.label(s)
        if label then self.font:draw(label, x + math.max(size, 3) + 3, y - 3, paint(ink, 0.92, 0.94, 1, 0.9)) end
        ::continue::
    end
end

-- `ui/galaxymap_glow` draws a point glow's light on a quad this share of its size.
local GLOW_SHRINK = 0.6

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

---The link and dot meshes, built again when a colour, alpha or size changed since the last draw.
function GalaxyMap:buildMeshes(changed)
    local graph = self.graph
    local n, nl = #graph.systems, #graph.links
    local m = self.meshes
    -- Nothing worked out again since the last build: the meshes stand.
    if m and not changed then return m end
    if m and same(m.cr, self.colorR, n) and same(m.cg, self.colorG, n) and same(m.cb, self.colorB, n)
        and same(m.sizes, self.sizeScales, n) and same(m.lr, self.linkR, nl) and same(m.lg, self.linkG, nl)
        and same(m.lb, self.linkB, nl) and same(m.la, self.linkA, nl) then
        return m
    end
    m = m or {}
    m.cr, m.cg, m.cb = copy(self.colorR, n, m.cr), copy(self.colorG, n, m.cg), copy(self.colorB, n, m.cb)
    m.sizes = copy(self.sizeScales, n, m.sizes)
    m.lr, m.lg, m.lb, m.la = copy(self.linkR, nl, m.lr), copy(self.linkG, nl, m.lg), copy(self.linkB, nl, m.lb),
        copy(self.linkA, nl, m.la)
    local lines = Mesh.Create()
    for li, link in ipairs(graph.links) do
        local a, b = graph.systems[link.a], graph.systems[link.b]
        local r, g, bl, al = m.lr[li], m.lg[li], m.lb[li], m.la[li]
        lines:addVertex(a.x, a.y, a.z, r, g, bl, al, 0)
        lines:addVertex(b.x, b.y, b.z, r, g, bl, al, 0)
        lines:addIndex(2 * li - 2)
        lines:addIndex(2 * li - 1)
    end
    local dots = Mesh.Create()
    for i, s in ipairs(graph.systems) do
        -- The corner (0/1) packed with the density and the size scale (`vertex/galaxymap`).
        local d = 2 * math.floor(s.density * 255 + 0.5)
        local k = 2 * math.floor(math.min(m.sizes[i], 255) * 64 + 0.5)
        local r, g, b = m.cr[i], m.cg[i], m.cb[i]
        dots:addVertex(s.x, s.y, s.z, r, g, b, d, k)
        dots:addVertex(s.x, s.y, s.z, r, g, b, d + 1, k)
        dots:addVertex(s.x, s.y, s.z, r, g, b, d + 1, k + 1)
        dots:addVertex(s.x, s.y, s.z, r, g, b, d, k + 1)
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
    p.mode.x, p.mode.y, p.mode.z, p.mode.w = mode, params.turned and 1 or 0, params.depthScale, alpha
    p.dots.x, p.dots.y, p.dots.z, p.dots.w = dotSize or 0, sized and 1 or 0, alphaBase or 1, alphaDensity or 0
end

---Draws the links, halos and dots as meshes (built once, drawn with the projection's numbers).
function GalaxyMap:drawMeshes(params, options, dot, big, changed)
    local m = self:buildMeshes(changed)
    local pass = Renderer:currentPass()
    local area = { params.x, params.y, 0, 0 }
    local flat = Cache.Shader('galaxymap', 'ui/galaxymap_flat')
    pass:setPipeline(Pipelines.get(flat, MESH_STATES.lines))
    meshParams(pass, flat, params, area, 0, 1)
    pass:drawMesh(m.lines)
    -- Halos, additive: the point glow's light of a quad 4.5 times a dot's size (4 a normal system's)
    -- plus its padding, as `DrawEx.PointGlow` draws it, on a quad GLOW_SHRINK of that.
    if not dot or options.glow then
        local shader = Cache.Shader('galaxymap', 'ui/galaxymap_glow')
        pass:setPipeline(Pipelines.get(shader, MESH_STATES.glow))
        local pad = 32 * GLOW_SHRINK
        if dot then
            meshParams(pass, shader, params, area, 2, 1, dot * 2.25 * GLOW_SHRINK, false, 0.22, 0.35, pad)
        else
            -- Stronger than the point glow's 0.35: alone (not overlapping), the smaller quad loses more.
            meshParams(pass, shader, params, area, 2, 1, big * 2 * GLOW_SHRINK, true, 0.8, 0, pad)
        end
        pass:drawMesh(m.dots)
    end
    local shader = Cache.Shader('galaxymap', 'ui/galaxymap_dot')
    pass:setPipeline(Pipelines.get(shader, MESH_STATES.dots))
    -- Dots: a small dot's disc as wide as the square it was; a normal system's as `ui/circle` (its
    -- radius, twice as bright).
    if dot then
        meshParams(pass, shader, params, area, 1, 1, dot * 0.5 / 0.75, false, 1, 0, 0, 1)
    else
        meshParams(pass, shader, params, area, 1, 1, big / 0.75, true, 0.8, 0, 0, 2)
    end
    pass:drawMesh(m.dots)
end

---The haze's cells: systems gathered into cells about two links wide, each { x, y, z (the middle),
---count, density, r, g, b (sums) }. One light a cell, not a system: a few hundred for a thousand
---systems, the core strongest, the arms faint, the thin rim hardly.
function GalaxyMap:hazeCells(xs, ys, zs, options)
    local graph = self.graph
    local size = 2 * (graph.medianLink > 0 and graph.medianLink or 1)
    local cells, list = {}, {}
    for i, s in ipairs(graph.systems) do
        local key = (math.floor(xs[i] / size) + 2048) * 4096 + (math.floor(ys[i] / size) + 2048)
        if zs then key = key * 64 + (math.floor(zs[i] / size) + 32) end
        local c = cells[key]
        if not c then
            c = { 0, 0, 0, 0, 0, 0, 0, 0 }
            cells[key] = c
            list[#list + 1] = c
        end
        c[1], c[2], c[3], c[4], c[5] = c[1] + xs[i], c[2] + ys[i], c[3] + (zs and zs[i] or 0), c[4] + 1, c[5] + s.density
        if options.hazeColor then
            local r, g, b = options.hazeColor(s)
            c[6], c[7], c[8] = c[6] + r, c[7] + g, c[8] + b
        end
    end
    return list
end

---A haze cell's light: its middle, colour, alpha and size scale.
local function hazeLight(c, colored)
    local k = c[4]
    local r, g, b
    if colored then
        r, g, b = c[6] / k, c[7] / k, c[8] / k
    else
        local d = math.sqrt(c[5] / k)
        r = HAZE_COOL[1] + (HAZE_WARM[1] - HAZE_COOL[1]) * d
        g = HAZE_COOL[2] + (HAZE_WARM[2] - HAZE_COOL[2]) * d
        b = HAZE_COOL[3] + (HAZE_WARM[3] - HAZE_COOL[3]) * d
    end
    return c[1] / k, c[2] / k, c[3] / k, r, g, b, math.min(0.45, 0.07 + 0.05 * k), 1 + 0.12 * math.sqrt(k)
end

---The haze one light at a time (where the positions are not the systems' own: the topological view).
function GalaxyMap:drawHaze(xs, ys, zs, project, scale, options)
    local reach = 3.2 * (self.graph.medianLink > 0 and self.graph.medianLink or 1) * scale
    local glow = self.glow
    for _, c in ipairs(self:hazeCells(xs, ys, zs, options)) do
        local cx, cy, cz, r, g, b, a, k = hazeLight(c, options.hazeColor ~= nil)
        local x, y = project(cx, cy, cz)
        DrawEx.PointGlow(x, y, reach * k, paint(glow, r, g, b, a))
    end
end

---The haze as one mesh of cell lights (built again when the haze's colours change).
function GalaxyMap:drawHazeMesh(params, options)
    local graph = self.graph
    local colored = options.hazeColor ~= nil
    local m = self.hazeMeshes
    local tint
    if colored then
        tint = self.hazeTint or {}
        for i, s in ipairs(graph.systems) do
            local r, g, b = options.hazeColor(s)
            tint[3 * i - 2], tint[3 * i - 1], tint[3 * i] = r, g, b
        end
        self.hazeTint = tint
    end
    local n3 = 3 * #graph.systems
    if not m or m.colored ~= colored or (colored and not same(m.tint, tint, n3)) then
        local xs, ys, zs = {}, {}, {}
        for i, s in ipairs(graph.systems) do xs[i], ys[i], zs[i] = s.x, s.y, s.z end
        local mesh = Mesh.Create()
        for i, c in ipairs(self:hazeCells(xs, ys, zs, options)) do
            local x, y, z, r, g, b, a, k = hazeLight(c, colored)
            -- Alpha in the density's place, size scale in its own (`vertex/galaxymap`).
            local d = 2 * math.floor(a * 255 + 0.5)
            local q = 2 * math.floor(k * 64 + 0.5)
            mesh:addVertex(x, y, z, r, g, b, d, q)
            mesh:addVertex(x, y, z, r, g, b, d + 1, q)
            mesh:addVertex(x, y, z, r, g, b, d + 1, q + 1)
            mesh:addVertex(x, y, z, r, g, b, d, q + 1)
            local v = 4 * (i - 1)
            mesh:addQuad(v, v + 1, v + 2, v + 3)
        end
        m = { mesh = mesh, colored = colored, tint = colored and copy(tint, n3) or nil }
        self.hazeMeshes = m
    end
    local pass = Renderer:currentPass()
    local shader = Cache.Shader('galaxymap', 'ui/galaxymap_glow')
    pass:setPipeline(Pipelines.get(shader, MESH_STATES.glow))
    -- As `DrawEx.PointGlow(reach * k)`: half its size plus padding, on a GLOW_SHRINK quad.
    local reach = 3.2 * (graph.medianLink > 0 and graph.medianLink or 1) * params.scale
    meshParams(pass, shader, params, { 0, 0, 0, 0 }, 2, 1, 0.5 * reach * GLOW_SHRINK, false, 0, 1, 32 * GLOW_SHRINK)
    pass:drawMesh(m.mesh)
end

-- The clouds' ring fans: points round the circle, and the rings' radii and alphas (of the middle's),
-- a smooth fall from the middle to nothing at the edge.
local CLOUD_SIDES = 32
local CLOUD_RINGS = { { 0.3, 0.7 }, { 0.6, 0.3 }, { 1.0, 0 } }

-- Distant nebulae's tints: violet, teal, rose, deep blue.
local NEBULA_TINTS = { { 0.45, 0.25, 0.7 }, { 0.15, 0.5, 0.55 }, { 0.6, 0.22, 0.38 }, { 0.2, 0.3, 0.75 } }

-- The projection's numbers for meshes drawn in box units (the clouds): unused but the block's.
local CLOUD_PARAMS = {
    turned = false, cosYaw = 1, sinYaw = 0, cosTilt = 1, sinTilt = 0, stretch = 1,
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

---Deep space filling the box: its stars and nebulae are made once, from the galaxy's seed, in box
---units (0..1), and drawn each frame shifted a little with the turn.
function GalaxyMap:drawBackdrop(x0, y0, w, h, yaw)
    if not self.backdrop then
        local rng = RNG.Create((self.graph.seed or 1) + 7919)
        local stars, nebulae = {}, {}
        for i = 1, 320 do
            -- Most faint, a few bright; a few bigger.
            local b = rng:getUniform() ^ 3
            stars[i] = { rng:getUniform(), rng:getUniform(), 0.15 + 0.85 * b, rng:getUniform() < 0.06 and 2 or 1,
                0.6 + 0.4 * rng:getUniform() }
        end
        -- Three broad clouds round the middle, behind the galaxy, each its own tint.
        local first = rng:getInt(1, #NEBULA_TINTS)
        for i = 1, 3 do
            local t = NEBULA_TINTS[(first + i - 2) % #NEBULA_TINTS + 1]
            nebulae[i] = { 0.5 + rng:getUniformRange(-0.24, 0.24), 0.5 + rng:getUniformRange(-0.2, 0.2),
                0.28 + 0.14 * rng:getUniform(), t, 0.14 + 0.06 * rng:getUniform() }
        end
        self.backdrop = { stars = stars, nebulae = nebulae }
    end
    local ink = self.ink
    Imm.Rect(x0, y0, w, h, paint(ink, 0.008, 0.01, 0.022, 1))
    -- The clouds: a dim blue light in the middle (darker towards the edges) and the nebulae, one mesh.
    if not self.backdrop.clouds then
        local clouds = { { 0.5, 0.5, 0.55, { 0.1, 0.13, 0.26 }, 0.28 } }
        for _, n in ipairs(self.backdrop.nebulae) do clouds[#clouds + 1] = n end
        self.backdrop.clouds = self:cloudMesh(clouds)
    end
    local pass = Renderer:currentPass()
    local shader = Cache.Shader('galaxymap', 'ui/galaxymap_flat')
    pass:setPipeline(Pipelines.get(shader, MESH_STATES.dots))
    meshParams(pass, shader, CLOUD_PARAMS, { x0, y0, w, h }, 3, 1)
    pass:drawMesh(self.backdrop.clouds)
    -- Far stars drift a little with the turn (their depth), each wrapping round the box.
    local shift = yaw / (2 * math.pi) * 0.08
    for _, st in ipairs(self.backdrop.stars) do
        local u = (st[1] + shift * st[5]) % 1
        local px, py = x0 + u * w, y0 + st[2] * h
        local a = st[3]
        Imm.Rect(px, py, st[4], st[4], paint(ink, 0.8 + 0.2 * st[5], 0.85, 1, a))
    end
end

---Draws the cluster graph into the box.
function GalaxyMap:drawClusters(x0, y0, w, h, options)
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
            if graph.links[li].kind == "wild" then c = LINK_COLORS.wild end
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
        local label = options.labels ~= false and c.name and string.format("%s %d", c.name, #c.systems)
            or tostring(#c.systems)
        self.font:draw(label, x + r + 3, y - r, paint(ink, 0.9, 0.92, 1, 0.85))
    end
end

return GalaxyMap
