local DrawEx = require('UI.DrawEx')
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
end)

GalaxyMap.PALETTE = PALETTE
GalaxyMap.colorClusters = colorClusters

---Where the last draw put a system (in the cluster view: its cluster's node), or nil before a draw.
---@param id integer
---@return number|nil x, number|nil y
function GalaxyMap:screenOf(id)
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
---the scale grows by `zoom`. Returns the projection and its scale (pixels per galaxy unit).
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
    for i = 1, #xs do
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
    return function(x, y, z)
        local u, v, d = rot(x, y, z)
        return x0 + w * 0.5 + (u - cx) * scale, y0 + h * 0.5 - (v - cyy) * scale, d * depthScale
    end, scale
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
    local xs, ys, zs = {}, {}, nil
    if view == "topo" then
        local layout = self:topology()
        xs, ys = layout.x, layout.y
    else
        zs = {}
        for i, s in ipairs(graph.systems) do xs[i], ys[i], zs[i] = s.x, s.y, s.z end
    end
    local tilt, stretch = 0, 1
    if view == "side" then
        tilt, stretch = math.pi / 2, options.stretch or 1
    elseif view == "map" and (graph.dims == 3 or options.tiltFlat) then
        tilt = options.tilt or math.rad(60)
    end
    local f = options.focus
    local focus = f and xs[f] and { xs[f], ys[f], zs and zs[f] } or nil
    local project, scale = self:projector(xs, ys, zs, x0, y0, w, h, tilt, options.yaw or 0, stretch,
        options.fixedFit, focus, options.focusAmount, options.zoom)
    local ink, glow = self.ink, self.glow

    -- Each system's colour, once: the links take their ends' colours when tinted.
    local n = #graph.systems
    local cr, cg, cb = self.colorR, self.colorG, self.colorB
    for i, s in ipairs(graph.systems) do
        if options.color then cr[i], cg[i], cb[i] = options.color(s) else cr[i], cg[i], cb[i] = self:clusterColor(s) end
    end

    -- The haze, under the links and systems.
    if options.haze then self:drawHaze(xs, ys, zs, project, scale, options) end

    -- Links, under the systems: by kind, or tinted by their ends' colours.
    for _, link in ipairs(graph.links) do
        local la, lb = link.a, link.b
        local ax, ay = project(xs[la], ys[la], zs and zs[la])
        local bx, by = project(xs[lb], ys[lb], zs and zs[lb])
        local r, g, b, a
        if options.linkColor then r, g, b, a = options.linkColor(link) end
        if not r and options.tintLinks and link.kind ~= "wild" then
            r, g, b = 0.5 * (cr[la] + cr[lb]), 0.5 * (cg[la] + cg[lb]), 0.5 * (cb[la] + cb[lb])
            a = link.kind == "tree" and 0.5 or 0.32
        end
        if not r then
            local c = LINK_COLORS[link.kind] or LINK_COLORS.extra
            if link.kind ~= "wild" and not options.color and graph.systems[la].cluster ~= graph.systems[lb].cluster then
                c = LINK_COLORS.between
            end
            r, g, b, a = c[1], c[2], c[3], c[4]
        end
        Imm.Line(ax, ay, bx, by, paint(ink, r, g, b, a), link.kind == "wild" and 1.5 or 1.2)
    end

    -- The systems: where each goes and how big, then all the halos (additive) and then all the dots
    -- (alpha), so that each pass draws in one batch.
    local big = n <= 30 and 6 or (n <= 150 and 4 or 2.6)
    local dot = DOT_SIZE[options.points or "normal"]
    local screenX, screenY, sizes = self.screenX, self.screenY, self.sizes
    for i, s in ipairs(graph.systems) do
        local x, y, near = project(xs[i], ys[i], zs and zs[i])
        screenX[i], screenY[i] = x, y
        local sizeScale = options.size and options.size(s) or 1
        sizes[i] = dot and dot * sizeScale or big * (0.7 + 0.6 * s.density) * (1 + 0.9 * near) * sizeScale
    end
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

    -- Markers and labels on top.
    local highlight = options.highlight
    if highlight == nil then highlight = graph.start end
    for i, s in ipairs(graph.systems) do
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
    end
end

---The haze: systems gathered into cells about two links wide, each cell a wide faint light whose
---strength grows with the systems in it. The core is brightest, the arms glow faintly, the thin rim
---hardly. One light a cell, not a system: a few hundred lights for a thousand systems.
function GalaxyMap:drawHaze(xs, ys, zs, project, scale, options)
    local graph = self.graph
    local link = graph.medianLink > 0 and graph.medianLink or 1
    local size = 2 * link
    local cells, list = {}, {}
    for i, s in ipairs(graph.systems) do
        local key = (math.floor(xs[i] / size) + 2048) * 4096 + (math.floor(ys[i] / size) + 2048)
        if zs then key = key * 64 + (math.floor(zs[i] / size) + 32) end
        local c = cells[key]
        if not c then
            c = { 0, 0, 0, 0, 0, 0, 0, 0 } -- x, y, z, count, density, r, g, b
            cells[key] = c
            list[#list + 1] = c
        end
        c[1], c[2], c[3], c[4], c[5] = c[1] + xs[i], c[2] + ys[i], c[3] + (zs and zs[i] or 0), c[4] + 1, c[5] + s.density
        if options.hazeColor then
            local r, g, b = options.hazeColor(s)
            c[6], c[7], c[8] = c[6] + r, c[7] + g, c[8] + b
        end
    end
    local reach = 3.2 * link * scale
    local glow = self.glow
    for _, c in ipairs(list) do
        local k = c[4]
        local x, y = project(c[1] / k, c[2] / k, c[3] / k)
        local r, g, b
        if options.hazeColor then
            r, g, b = c[6] / k, c[7] / k, c[8] / k
        else
            local d = math.sqrt(c[5] / k)
            r = HAZE_COOL[1] + (HAZE_WARM[1] - HAZE_COOL[1]) * d
            g = HAZE_COOL[2] + (HAZE_WARM[2] - HAZE_COOL[2]) * d
            b = HAZE_COOL[3] + (HAZE_WARM[3] - HAZE_COOL[3]) * d
        end
        DrawEx.PointGlow(x, y, reach * (1 + 0.12 * math.sqrt(k)), paint(glow, r, g, b, math.min(0.45, 0.07 + 0.05 * k)))
    end
end

-- The unit circle's points for the soft discs' polygons.
local DISC_SIDES = 28
local DISC_COS, DISC_SIN = {}, {}
for i = 0, DISC_SIDES do
    DISC_COS[i], DISC_SIN[i] = math.cos(i / DISC_SIDES * 2 * math.pi), math.sin(i / DISC_SIDES * 2 * math.pi)
end

---A soft round light: stacked faint polygons, denser towards the middle. (The point glow shape keeps
---a bright core at any size, a star rather than a cloud, and the circle shape breaks up when large.)
local function softDisc(color, x, y, radius, r, g, b, a, steps)
    paint(color, r, g, b, a)
    for k = steps, 1, -1 do
        local rad = radius * k / steps
        for i = 0, DISC_SIDES - 1 do
            Imm.Tri(x, y, x + rad * DISC_COS[i], y + rad * DISC_SIN[i],
                x + rad * DISC_COS[i + 1], y + rad * DISC_SIN[i + 1], color)
        end
    end
end

-- Distant nebulae's tints: violet, teal, rose, deep blue.
local NEBULA_TINTS = { { 0.45, 0.25, 0.7 }, { 0.15, 0.5, 0.55 }, { 0.6, 0.22, 0.38 }, { 0.2, 0.3, 0.75 } }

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
                0.28 + 0.14 * rng:getUniform(), t, 0.02 + 0.008 * rng:getUniform() }
        end
        self.backdrop = { stars = stars, nebulae = nebulae }
    end
    local ink, glow = self.ink, self.glow
    Imm.Rect(x0, y0, w, h, paint(ink, 0.008, 0.01, 0.022, 1))
    local size = math.max(w, h)
    -- A dim blue light in the middle, darker towards the edges.
    softDisc(glow, x0 + w * 0.5, y0 + h * 0.5, size * 0.55, 0.1, 0.13, 0.26, 0.04, 8)
    for _, n in ipairs(self.backdrop.nebulae) do
        local c = n[4]
        softDisc(glow, x0 + n[1] * w, y0 + n[2] * h, n[3] * size, c[1], c[2], c[3], n[5], 8)
    end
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
