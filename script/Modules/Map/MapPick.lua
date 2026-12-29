-- What is under the map's cursor (doc/script/map.md, "Scale" and "Controls"): what a click selects, a
-- double click flies to and the wheel closes on.
--
-- A star, planet or moon is all of its drawn disc. Other things are marks: the nearest within `PICK_PX`,
-- where a body wins at about the same spot. On a disc too large to be a mark itself (a surface), what is
-- in front of it can still be had on its own mark, and a belt's rock on itself.

-- How far from the cursor a mark's middle may be, pixels; a larger disc is a surface.
local PICK_PX = 16
-- By how much a mark gives way to a body, pixels: a ship more than a station or an ore field.
local GIVES_PX, SHIP_GIVES_PX = 4, 6
-- The largest a glyph is drawn, and the size of a discovery mark, pixels in radius.
local GLYPH_PX, MARK_PX = 24, 8
-- How far off a rock the cursor may be over a surface, pixels.
local ROCK_PX = 3
local BODY = { star = true, planet = true, moon = true }
-- Discovery's marks are of the player's system: a remembered one (`MapRemembered`) has none.
local NO_MARKS = {}

return function(MapView)
    local DiscoveryRenderSystem = require("Modules.UI.Systems.DiscoveryRenderSystem")
    local MIN_PX, posOf = MapView.MIN_PX, MapView.posOf

    ---Whether the cursor is on a body as it is drawn (`map/body`: a sphere, no smaller than its kind's
    ---smallest size), by the eye's ray through it (`dx`, `dy`, `dz`: `MapCamera:ray`).
    ---@param e table
    ---@return boolean on
    ---@return boolean surface Whether it is drawn larger than a mark
    ---@return number depth Of its middle
    function MapView:onBody(e, dx, dy, dz)
        local cam = self.camera
        local eye = cam.eye
        local x, y, z = e.mx - eye[1], e.my - eye[2], e.mz - eye[3]
        local depth = -(x * cam.bx + y * cam.by + z * cam.bz)
        local radius = e.radius * self.sysScale
        local surface = depth <= 0 or cam:pixels(radius, depth) > PICK_PX
        if not surface then radius = math.max(radius, MIN_PX[e.kind] / cam:pixels(1, depth)) end
        local along = x * dx + y * dy + z * dz
        local off2 = x * x + y * y + z * z - along * along / (dx * dx + dy * dy + dz * dz)
        return along > 0 and off2 <= radius * radius, surface, depth
    end

    ---How large a thing other than a star, planet or moon is under the cursor, pixels in radius: its
    ---glyph, or its hull where the rendered scene shows that.
    ---@param e table
    ---@param depth number
    ---@return number
    local function markSize(self, e, depth)
        local least = MIN_PX[e.kind] or 3
        if e.kind == "field" or e.kind == "rocks" or e.kind == "battle" or e.kind == "sight" then
            return least
        end
        local px = self.camera:pixels(e.radius * self.sysScale, depth)
        return math.max(least, self:worldAlpha() > 0.5 and px or math.min(px, GLYPH_PX))
    end

    ---The body, thing or mark of the shown system under a pixel, or nil.
    ---@param mx number
    ---@param my number
    ---@return table|nil target `{ entry = e }`, with `surface` when it is a disc larger than a mark
    function MapView:pickEntry(mx, my)
        local cam = self.camera
        local dx, dy, dz = cam:ray(mx, my)
        -- The small body the cursor is on, the surface in front, the nearest mark, and the nearest of
        -- those the cursor is on.
        local body, bodyD, bodyDepth, surface, surfaceDepth = nil, math.huge, math.huge, nil, math.huge
        local near, nearD, on, onD = nil, math.huge, nil, math.huge

        local function mark(thing, d, size, gives)
            local off = d + gives
            if d < PICK_PX and off < nearD then near, nearD = thing, off end
            if d <= size and off < onD then on, onD = thing, off end
        end

        for _, e in ipairs(self.entries) do
            if (e.shown or 1) > 0.2 then
                local x, y, depth = cam:project(e.mx, e.my, e.mz)
                local d = x and math.sqrt((x - mx) ^ 2 + (y - my) ^ 2) or math.huge
                if not BODY[e.kind] then
                    if x then mark(e, d, markSize(self, e, depth), e.kind == "ship" and SHIP_GIVES_PX or GIVES_PX) end
                else
                    local over, large, middle = self:onBody(e, dx, dy, dz)
                    if over and large then
                        if middle < surfaceDepth then surface, surfaceDepth = e, middle end
                    elseif over then
                        if d < bodyD then body, bodyD, bodyDepth = e, d, middle end
                    elseif not large then
                        mark(e, d, 0, 0)
                    end
                end
            end
        end
        -- Discovery's marks: a located signal, or where a detected thing may be.
        for _, m in ipairs(self.away and NO_MARKS or DiscoveryRenderSystem.marks()) do
            local x, y = self:worldToScreen(m.pos)
            if x then mark(m, math.sqrt((x - mx) ^ 2 + (y - my) ^ 2), MARK_PX, GIVES_PX) end
        end

        -- A moon behind the surface is hidden by it.
        if bodyDepth > surfaceDepth then body = nil end
        local found = body or (surface and on)
        if not surface then found = found or near or on end
        if found then return { entry = found.thing and self:markEntry(found) or found } end
        -- The rocks give way to all of these, but not to a surface behind them.
        local rock = self:pickRock(mx, my, surface and ROCK_PX * ROCK_PX or PICK_PX * PICK_PX)
        if rock and surface then
            local _, _, depth = cam:project(self:toMap(posOf(rock)))
            if not depth or depth > surfaceDepth then rock = nil end
        end
        if rock then return { entry = rock } end
        return surface and { entry = surface, surface = true } or nil
    end

    ---What is under the cursor: a body when the system shows, else a galaxy system.
    function MapView:pick()
        local mp = Input:mouse():position()
        local mx, my = mp.x, mp.y
        self.hovered = nil
        if self:overControls(mx, my) then return end
        local best = self.bodyAlpha > 0.4 and self:pickEntry(mx, my) or nil
        if not best and self.sysAlpha < 0.6 then
            local sc, bestD = self.screen, PICK_PX * PICK_PX
            for i = 1, self.data.count do
                local x = sc.x[i]
                if x then
                    local dd = (x - mx) ^ 2 + (sc.y[i] - my) ^ 2
                    if dd < bestD then best, bestD = { system = i }, dd end
                end
            end
        end
        self.hovered = best
    end
end
