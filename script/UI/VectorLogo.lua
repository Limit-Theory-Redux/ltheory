local ffi = require("ffi")
local SvgPath = require("Shared.Helpers.SvgPath")
local Pipelines = require("Render.Pipelines")

-- The logo's files, and how far a line may lie from the curve it stands for (each file's units: a
-- tenth of a pixel on a 4K screen).
local MARK, MARK_TOLERANCE = "./res/images/LTR-logo-mark.svg", 0.1
local TITLE, TITLE_TOLERANCE = "./res/images/LTR-logo-title.svg", 0.01
-- The shader's array size and its ways to cut a shape short (`fragment/ui/vector_shape`).
local MAX_EDGES = 64
local CUT_NONE, CUT_WIPE, CUT_ORBIT = 0, 1, 2
-- Rows of the title under this height (its units) are the second line.
local SECOND_LINE = 25

---@type PipelineState
local STATE = { blend = BlendMode.Alpha, vertex = VertexLayout.Fullscreen }

---@class LogoPiece one part of the logo that is drawn by itself: a letter, an arc, the orbit
---@field id string
---@field stroke number
---@field strokeUnder boolean
---@field count integer its edges
---@field ends ffi.cdata* float[4 * count]
---@field arcs ffi.cdata* float[4 * count]
---@field x0 number the bounds, in its file's units, without the stroke
---@field y0 number
---@field x1 number
---@field y1 number

---@class LogoCut what of a piece shows; without one, all of it
---@field wipe number[]|nil { x, y, limit }: what lies up to `limit` along the direction (x, y)
---@field orbit number|nil the angle (radians) the orbit is drawn to, clockwise from the large body
---@field tip number|nil the length of the orbit's tapering tip (radians)
---@field large number|nil 0..1 how much of the large body shows
---@field small number|nil 0..1 how much of the small body shows

---The game's logo drawn from the paths of its SVG files, each piece by itself, sharp at any size: the
---mark (an orbit with a large and a small body on it round four arcs) and the title (LIMIT THEORY,
---REDUX and the lines beside it). A drawing is placed by the window pixel of its origin and its pixels
---a unit. Its shape and colours are the files'; a piece may be cut short while it comes into view.
---@class VectorLogo
---@field mark { width: number, height: number, orbit: LogoPiece, arcs: LogoPiece[], x: number, y: number, radius: number, half: number, large: number[], small: number[] }
---@field title { width: number, height: number, letters: LogoPiece[], redux: LogoPiece[], lines: LogoPiece[] }
---@overload fun(self: VectorLogo): VectorLogo class internal
---@overload fun(): VectorLogo class external
local VectorLogo = Class("VectorLogo", function(self)
    self:loadMark()
    self:loadTitle()
end)

---@param shape SvgShape
---@param outlines SvgOutline[]
---@return LogoPiece
local function pieceOf(shape, outlines)
    local piece = { id = shape.id, stroke = shape.stroke, strokeUnder = shape.strokeUnder, count = 0,
        x0 = math.huge, y0 = math.huge, x1 = -math.huge, y1 = -math.huge }
    for _, o in ipairs(outlines) do
        piece.count = piece.count + #o.edges
        piece.x0, piece.y0 = math.min(piece.x0, o.x0), math.min(piece.y0, o.y0)
        piece.x1, piece.y1 = math.max(piece.x1, o.x1), math.max(piece.y1, o.y1)
    end
    assert(piece.count <= MAX_EDGES, "VectorLogo: too many edges in " .. shape.id)
    piece.ends = ffi.new("float[?]", 4 * piece.count)
    piece.arcs = ffi.new("float[?]", 4 * piece.count)
    local i = 0
    for _, o in ipairs(outlines) do
        for _, e in ipairs(o.edges) do
            local a, b = piece.ends + i, piece.arcs + i
            a[0], a[1], a[2], a[3] = e.x0, e.y0, e.x1, e.y1
            if e.r then
                local mx, my = (e.x0 + e.x1) / 2 - e.cx, (e.y0 + e.y1) / 2 - e.cy
                b[0], b[1], b[2], b[3] = e.cx, e.cy, e.r, math.min(1, math.sqrt(mx * mx + my * my) / e.r)
            end
            i = i + 4
        end
    end
    return piece
end

---@param inner SvgOutline
---@param outer SvgOutline
local function within(inner, outer)
    return inner ~= outer and inner.x0 >= outer.x0 and inner.x1 <= outer.x1 and inner.y0 >= outer.y0
        and inner.y1 <= outer.y1
end

---@private
function VectorLogo:loadMark()
    local drawing = SvgPath.read(MARK, MARK_TOLERANCE)
    local mark = { width = drawing.width, height = drawing.height, arcs = {} }
    for _, shape in ipairs(drawing.shapes) do
        local piece = pieceOf(shape, shape.outlines)
        if shape.id == "orbit" then
            mark.orbit = piece
            -- The orbit is a ring (its outer edge's bounds are the piece's) with two bodies on it, whose
            -- edges are its smaller arcs.
            mark.x, mark.y = (piece.x0 + piece.x1) / 2, (piece.y0 + piece.y1) / 2
            local outer = (piece.x1 - piece.x0) / 2
            local hole = shape.outlines[2]
            local inner = (hole.x1 - hole.x0) / 2
            mark.radius, mark.half = (outer + inner) / 2, (outer - inner) / 2
            local sums = {}
            for _, o in ipairs(shape.outlines) do
                for _, e in ipairs(o.edges) do
                    if e.r and e.r < inner / 2 then
                        local side = e.cx < mark.x and "large" or "small"
                        local s = sums[side] or { 0, 0, 0, 0 }
                        s[1], s[2], s[3], s[4] = s[1] + e.cx, s[2] + e.cy, s[3] + e.r, s[4] + 1
                        sums[side] = s
                    end
                end
            end
            for side, s in pairs(sums) do mark[side] = { s[1] / s[4], s[2] / s[4], s[3] / s[4] } end
        else
            mark.arcs[#mark.arcs + 1] = piece
        end
    end
    self.mark = mark
end

---@private
function VectorLogo:loadTitle()
    local drawing = SvgPath.read(TITLE, TITLE_TOLERANCE)
    local title = { width = drawing.width, height = drawing.height, letters = {}, redux = {}, lines = {} }
    for _, shape in ipairs(drawing.shapes) do
        if shape.id:find("^line") then
            title.lines[#title.lines + 1] = pieceOf(shape, shape.outlines)
        else
            -- One piece a letter: an outline inside another's bounds is a hole in it.
            for _, outer in ipairs(shape.outlines) do
                local letter, isHole = { outer }, false
                for _, other in ipairs(shape.outlines) do
                    if within(other, outer) then letter[#letter + 1] = other end
                    if within(outer, other) then isHole = true end
                end
                if not isHole then
                    local list = outer.y0 < SECOND_LINE and title.letters or title.redux
                    list[#list + 1] = pieceOf(shape, letter)
                end
            end
        end
    end
    local function leftToRight(a, b) return a.x0 < b.x0 end
    table.sort(title.letters, leftToRight)
    table.sort(title.redux, leftToRight)
    table.sort(title.lines, leftToRight)
    self.title = title
end

---@private
function VectorLogo:pipeline()
    if not self.shader then
        self.shader = Cache.Shader("fullscreen_ndc", "ui/vector_shape")
        self.Params = self.shader:blockType("Params")
    end
    return Pipelines.get(self.shader, STATE)
end

---Makes the pipeline ahead, for passes like the current one: made with the first drawing, it would hold
---up that frame.
function VectorLogo:warm()
    Renderer:currentPass():warmPipeline(self:pipeline())
end

---Begins drawing into the current pass, a window of `w` by `h` pixels; `finish` ends it.
---@param w number
---@param h number
function VectorLogo:begin(w, h)
    local pipeline = self:pipeline()
    self.pass, self.w, self.h = Renderer:currentPass(), w, h
    self.pass:setPipeline(pipeline)
end

---Draws a piece with its drawing's origin at (`x`, `y`) in window pixels, `scale` pixels a unit.
---@param piece LogoPiece
---@param x number
---@param y number
---@param scale number
---@param alpha number|nil 1 by default
---@param cut LogoCut|nil
function VectorLogo:draw(piece, x, y, scale, alpha, cut)
    alpha = alpha or 1
    if alpha <= 0.002 or scale <= 0 then return end
    -- Only the pixels round it: its bounds, its stroke and a pixel.
    local pad = piece.stroke * scale + 1
    local x0 = math.max(0, math.floor(x + piece.x0 * scale - pad))
    local y0 = math.max(0, math.floor(y + piece.y0 * scale - pad))
    local x1 = math.min(self.w, math.ceil(x + piece.x1 * scale + pad))
    local y1 = math.min(self.h, math.ceil(y + piece.y1 * scale + pad))
    if x1 <= x0 or y1 <= y0 then return end

    local pass = self.pass
    pass:setScissor(x0, self.h - y1, x1 - x0, y1 - y0) -- (it counts rows from the bottom)
    local p = pass:alloc(self.Params)
    p.shapeView.x, p.shapeView.y, p.shapeView.z, p.shapeView.w = self.w, self.h, 1 / scale, alpha
    p.shapePlace.x, p.shapePlace.y, p.shapePlace.z = x, y, piece.stroke
    p.shapePlace.w = piece.strokeUnder and 1 or 0
    p.shapeCut.x, p.shapeCut.y = CUT_NONE, piece.count
    if cut and cut.wipe then
        p.shapeCut.x, p.shapeCut.z = CUT_WIPE, cut.wipe[3]
        p.shapeWay.x, p.shapeWay.y = cut.wipe[1], cut.wipe[2]
    elseif cut and cut.orbit then
        local mark = self.mark
        p.shapeCut.x, p.shapeCut.z, p.shapeCut.w = CUT_ORBIT, cut.orbit, cut.tip
        p.shapeWay.x, p.shapeWay.y, p.shapeWay.z, p.shapeWay.w = mark.x, mark.y, mark.radius, mark.half
        local bodies, large, small = p.shapeBody, mark.large, mark.small
        bodies[0], bodies[1], bodies[2], bodies[3] = large[1], large[2], large[3], cut.large or 0
        bodies[4], bodies[5], bodies[6], bodies[7] = small[1], small[2], small[3], cut.small or 0
    end
    ffi.copy(p.shapeEnds, piece.ends, 16 * piece.count)
    ffi.copy(p.shapeArcs, piece.arcs, 16 * piece.count)
    pass:drawFullscreen()
end

---Ends what `begin` began: the pass draws to the whole window again.
function VectorLogo:finish()
    self.pass:clearScissor()
    self.pass = nil
end

return VectorLogo
